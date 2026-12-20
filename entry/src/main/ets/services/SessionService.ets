import { OpenCodeClient } from '../network/OpenCodeClient';
import { OpenCodeError, OpenCodeErrorKind } from '../network/OpenCodeError';
import {
  Session,
  SessionCreateRequest,
  SessionEnvelope,
  SessionLocationInput,
  SessionsResponse
} from '../models/Session';

export const SESSIONS_PATH: string = '/api/session';
export const SESSION_LIST_LIMIT: number = 50;
export const CATALOG_TIMEOUT_MS: number = 8000;

/**
 * Query used to list the newest sessions of one project. The server accepts
 * `project` as a `Project.ID`, `limit` as a string and `order=desc`.
 */
export function buildSessionsPath(projectID: string): string {
  return `${SESSIONS_PATH}?project=${encodeURIComponent(projectID)}&limit=${SESSION_LIST_LIMIT}&order=desc`;
}

/** Path for `GET /api/session/{sessionID}`; the id is path-encoded. */
export function buildSessionPath(sessionID: string): string {
  return `${SESSIONS_PATH}/${encodeURIComponent(sessionID)}`;
}

/** Transport view used by SessionService; replaced by a fake in host tests. */
export interface SessionClient {
  getSessions(projectID: string): Promise<SessionsResponse>;
  getSession(sessionID: string): Promise<SessionEnvelope>;
  createSession(request: SessionCreateRequest): Promise<SessionEnvelope>;
}

class HttpSessionClient implements SessionClient {
  private readonly client: OpenCodeClient;

  constructor(address: string, port: number, password: string) {
    this.client = new OpenCodeClient({
      address: address,
      port: port,
      password: password,
      connectTimeoutMs: CATALOG_TIMEOUT_MS,
      readTimeoutMs: CATALOG_TIMEOUT_MS
    });
  }

  async getSessions(projectID: string): Promise<SessionsResponse> {
    return this.client.getJson<SessionsResponse>(buildSessionsPath(projectID));
  }

  async getSession(sessionID: string): Promise<SessionEnvelope> {
    return this.client.getJson<SessionEnvelope>(buildSessionPath(sessionID));
  }

  async createSession(request: SessionCreateRequest): Promise<SessionEnvelope> {
    return this.client.postJson<SessionEnvelope>(SESSIONS_PATH, JSON.stringify(request));
  }
}

function isValidSession(session: Session): boolean {
  return typeof session.id === 'string' && session.id.length > 0 &&
    typeof session.projectID === 'string' && session.projectID.length > 0 &&
    typeof session.time === 'object' && session.time !== null;
}

/**
 * Business methods for sessions (M3): list by project and create.
 * `createSession` sends `location.directory` (the project canonical path) and
 * an optional title that is omitted when blank.
 */
export class SessionService {
  private readonly client: SessionClient;

  constructor(client: SessionClient) {
    this.client = client;
  }

  static forServer(address: string, port: number, password: string): SessionService {
    return new SessionService(new HttpSessionClient(address, port, password));
  }

  async listSessions(projectID: string): Promise<Session[]> {
    const response: SessionsResponse = await this.client.getSessions(projectID);
    if (response === null || response === undefined || !Array.isArray(response.data)) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Sessions response is missing data');
    }
    const sessions: Session[] = response.data;
    for (let index = 0; index < sessions.length; index++) {
      const session: Session | null | undefined = sessions[index];
      if (session === null || session === undefined || !isValidSession(session)) {
        throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Session entry is missing required fields');
      }
    }
    return sessions;
  }

  /**
   * Fetch one session by id (`GET /api/session/{sessionID}`). A missing
   * session surfaces as an OpenCodeError with kind NotFound (HTTP 404).
   */
  async getSession(sessionID: string): Promise<Session> {
    if (sessionID.length === 0) {
      throw new OpenCodeError(OpenCodeErrorKind.InvalidRequest, 'Session id is empty');
    }
    const envelope: SessionEnvelope = await this.client.getSession(sessionID);
    if (envelope === null || envelope === undefined || envelope.data === null ||
      envelope.data === undefined || !isValidSession(envelope.data)) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Session response is missing required fields');
    }
    return envelope.data;
  }

  async createSession(canonical: string, title: string): Promise<Session> {
    const location: SessionLocationInput = { directory: canonical };
    const request: SessionCreateRequest = { location: location };
    const trimmedTitle: string = title.trim();
    if (trimmedTitle.length > 0) {
      request.title = trimmedTitle;
    }
    const envelope: SessionEnvelope = await this.client.createSession(request);
    if (envelope === null || envelope === undefined || envelope.data === null ||
      envelope.data === undefined || !isValidSession(envelope.data)) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Created session is missing required fields');
    }
    return envelope.data;
  }
}

/**
 * Whether a persisted selection is gone from the server. The session list only
 * returns the newest 50 entries, so absence from that page is not proof of
 * deletion: ask the server by id instead.
 *   - exists        -> false (keep the selection)
 *   - HTTP 404      -> true  (safe to clear)
 *   - other failure -> false (conservative: never clear on an uncertain lookup)
 */
export async function isSelectedSessionGone(service: SessionService, sessionID: string): Promise<boolean> {
  try {
    await service.getSession(sessionID);
    return false;
  } catch (error) {
    if (error instanceof OpenCodeError && error.kind === OpenCodeErrorKind.NotFound) {
      return true;
    }
    return false;
  }
}
