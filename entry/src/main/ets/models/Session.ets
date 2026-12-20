import { SessionModelRef } from './SessionModel';

/**
 * `Session.Info` from `GET /api/session` and `POST /api/session` (OpenCode 2.6.x).
 *
 * Derived from `components.schemas.Session.Info` and `SessionsResponse` in
 * `GET /openapi.json`:
 *   - required: id, projectID, cost, tokens, time, location
 *   - optional: parentID, agent, model, outcome, title, subpath
 * Server-only fields not needed by M3 (fork, metadata, permissions, revert)
 * are intentionally omitted instead of guessed; add them from the spec when a
 * feature consumes them.
 */
export interface SessionTokenCache {
  read: number;
  write: number;
}

export interface SessionTokenUsage {
  input: number;
  output: number;
  reasoning: number;
  cache: SessionTokenCache;
}

export interface SessionTime {
  created: number;
  updated: number;
  busy?: number;
  idle?: number;
  viewed?: number;
  archived?: number;
}

export interface SessionLocation {
  directory: string;
  workspaceID?: string;
}

export interface Session {
  id: string;
  parentID?: string;
  projectID: string;
  agent?: string;
  model?: SessionModelRef;
  cost: number;
  tokens: SessionTokenUsage;
  outcome?: string;
  time: SessionTime;
  title?: string;
  subpath?: string;
  location: SessionLocation;
}

export interface SessionCursor {
  previous: string | null;
  next: string | null;
}

/** `GET /api/session` response: paginated `{ data, cursor }`. */
export interface SessionsResponse {
  data: Session[];
  cursor: SessionCursor;
}

/** `POST /api/session` / `GET /api/session/{id}` response wrapper. */
export interface SessionEnvelope {
  data: Session;
}

/** `Location.PublicRef` used by the create request. */
export interface SessionLocationInput {
  directory: string;
}

/** Body of `POST /api/session`; `location` defaults to the server cwd when omitted. */
export interface SessionCreateRequest {
  title?: string;
  location?: SessionLocationInput;
}

/** Trimmed title, or '' when the server has not assigned one yet. */
export function sessionDisplayTitle(session: Session): string {
  const title: string | undefined = session.title;
  if (title === undefined) {
    return '';
  }
  return title.trim();
}
