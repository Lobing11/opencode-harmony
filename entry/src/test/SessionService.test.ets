import { describe, it, expect } from '@ohos/hypium';
import { OpenCodeError, OpenCodeErrorKind } from '../main/ets/network/OpenCodeError';
import {
  Session,
  SessionCreateRequest,
  SessionEnvelope,
  SessionsResponse
} from '../main/ets/models/Session';
import {
  buildSessionPath,
  buildSessionsPath,
  isSelectedSessionGone,
  SESSIONS_PATH,
  SessionClient,
  SessionService
} from '../main/ets/services/SessionService';

function makeSession(id: string): Session {
  return {
    id: id,
    projectID: 'project-1',
    cost: 0,
    tokens: { input: 0, output: 0, reasoning: 0, cache: { read: 0, write: 0 } },
    time: { created: 1, updated: 2 },
    location: { directory: 'C:\\work\\demo' }
  };
}

class FakeSessionClient implements SessionClient {
  response: SessionsResponse = { data: [], cursor: { previous: null, next: null } };
  created: SessionEnvelope = { data: makeSession('ses_created') };
  fetched: SessionEnvelope = { data: makeSession('ses_fetched') };
  lastProjectID: string = '';
  lastSessionID: string = '';
  lastCreateRequest: SessionCreateRequest | undefined = undefined;
  badSessionsShape: boolean = false;
  badSessionShape: boolean = false;
  badCreateShape: boolean = false;
  error: OpenCodeError | undefined = undefined;
  sessionError: OpenCodeError | undefined = undefined;

  async getSession(sessionID: string): Promise<SessionEnvelope> {
    this.lastSessionID = sessionID;
    if (this.sessionError !== undefined) {
      throw this.sessionError;
    }
    if (this.badSessionShape) {
      const parsed: SessionEnvelope = JSON.parse('{}') as SessionEnvelope;
      return parsed;
    }
    return this.fetched;
  }

  async getSessions(projectID: string): Promise<SessionsResponse> {
    this.lastProjectID = projectID;
    if (this.error !== undefined) {
      throw this.error;
    }
    if (this.badSessionsShape) {
      const parsed: SessionsResponse = JSON.parse('{}') as SessionsResponse;
      return parsed;
    }
    return this.response;
  }

  async createSession(request: SessionCreateRequest): Promise<SessionEnvelope> {
    this.lastCreateRequest = request;
    if (this.error !== undefined) {
      throw this.error;
    }
    if (this.badCreateShape) {
      const parsed: SessionEnvelope = JSON.parse('{}') as SessionEnvelope;
      return parsed;
    }
    return this.created;
  }
}

async function listErrorKind(client: SessionClient): Promise<OpenCodeErrorKind | undefined> {
  try {
    await new SessionService(client).listSessions('project-1');
    return undefined;
  } catch (error) {
    if (error instanceof OpenCodeError) {
      return error.kind;
    }
    return OpenCodeErrorKind.Unknown;
  }
}

async function createErrorKind(client: SessionClient): Promise<OpenCodeErrorKind | undefined> {
  try {
    await new SessionService(client).createSession('C:\\work\\demo', 'title');
    return undefined;
  } catch (error) {
    if (error instanceof OpenCodeError) {
      return error.kind;
    }
    return OpenCodeErrorKind.Unknown;
  }
}

export default function sessionServiceTest() {
  describe('sessionService', () => {
    it('lists sessions of one project with a desc limit', 0, () => {
      expect(SESSIONS_PATH).assertEqual('/api/session');
      expect(buildSessionsPath('abc')).assertEqual('/api/session?project=abc&limit=50&order=desc');
      expect(buildSessionsPath('a/b c')).assertEqual('/api/session?project=a%2Fb%20c&limit=50&order=desc');
    });

    it('passes the project filter and returns the session page data', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.response = { data: [makeSession('ses_1')], cursor: { previous: null, next: 'next' } };
      const sessions: Session[] = await new SessionService(client).listSessions('project-1');
      expect(client.lastProjectID).assertEqual('project-1');
      expect(sessions.length).assertEqual(1);
      expect(sessions[0].id).assertEqual('ses_1');
    });

    it('rejects a sessions response without data', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.badSessionsShape = true;
      expect(await listErrorKind(client)).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('rejects session entries missing id or projectID', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      const broken: Session = makeSession('');
      client.response = { data: [broken], cursor: { previous: null, next: null } };
      expect(await listErrorKind(client)).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('creates a session with the canonical location and trimmed title', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      const created: Session = await new SessionService(client).createSession('C:\\work\\demo', '  M3 chat  ');
      const request: SessionCreateRequest | undefined = client.lastCreateRequest;
      expect(request !== undefined).assertTrue();
      if (request !== undefined) {
        expect(request.title === 'M3 chat').assertTrue();
        expect(request.location !== undefined).assertTrue();
        if (request.location !== undefined) {
          expect(request.location.directory).assertEqual('C:\\work\\demo');
        }
      }
      expect(created.id).assertEqual('ses_created');
    });

    it('omits the title field when the title is blank', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      await new SessionService(client).createSession('C:\\work\\demo', '   ');
      const request: SessionCreateRequest | undefined = client.lastCreateRequest;
      expect(request !== undefined).assertTrue();
      if (request !== undefined) {
        expect(request.title === undefined).assertTrue();
      }
    });

    it('rejects a created session envelope without data', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.badCreateShape = true;
      expect(await createErrorKind(client)).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('propagates transport errors unchanged', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.Timeout, 'timeout');
      expect(await listErrorKind(client)).assertEqual(OpenCodeErrorKind.Timeout);
      expect(await createErrorKind(client)).assertEqual(OpenCodeErrorKind.Timeout);
    });

    it('builds the session-by-id path with URL-encoded ids', 0, () => {
      expect(buildSessionPath('ses_1')).assertEqual('/api/session/ses_1');
      expect(buildSessionPath('a/b c?d')).assertEqual('/api/session/a%2Fb%20c%3Fd');
    });

    it('returns the session from GET /api/session/{id}', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.fetched = { data: makeSession('ses_old') };
      const session: Session = await new SessionService(client).getSession('ses_old');
      expect(client.lastSessionID).assertEqual('ses_old');
      expect(session.id).assertEqual('ses_old');
    });

    it('maps a 404 session lookup to NotFound', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.sessionError = new OpenCodeError(OpenCodeErrorKind.NotFound, 'HTTP 404', 404);
      let kind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
      try {
        await new SessionService(client).getSession('ses_missing');
      } catch (error) {
        if (error instanceof OpenCodeError) {
          kind = error.kind;
        }
      }
      expect(kind).assertEqual(OpenCodeErrorKind.NotFound);
    });

    it('rejects a session envelope without data', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.badSessionShape = true;
      let kind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
      try {
        await new SessionService(client).getSession('ses_1');
      } catch (error) {
        if (error instanceof OpenCodeError) {
          kind = error.kind;
        }
      }
      expect(kind).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('keeps selection when the session is outside the newest 50', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.response = { data: [makeSession('ses_new')], cursor: { previous: null, next: null } };
      client.fetched = { data: makeSession('ses_old') };
      const service: SessionService = new SessionService(client);
      const sessions: Session[] = await service.listSessions('project-1');
      expect(sessions.some((item: Session): boolean => item.id === 'ses_old')).assertFalse();
      expect(await isSelectedSessionGone(service, 'ses_old')).assertFalse();
      expect(client.lastSessionID).assertEqual('ses_old');
    });

    it('marks selection gone only on a 404 lookup', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.response = { data: [], cursor: { previous: null, next: null } };
      client.sessionError = new OpenCodeError(OpenCodeErrorKind.NotFound, 'HTTP 404', 404);
      const service: SessionService = new SessionService(client);
      await service.listSessions('project-1');
      expect(await isSelectedSessionGone(service, 'ses_missing')).assertTrue();
    });

    it('conservatively keeps selection when the lookup fails', 0, async () => {
      const client: FakeSessionClient = new FakeSessionClient();
      client.response = { data: [], cursor: { previous: null, next: null } };
      const service: SessionService = new SessionService(client);
      await service.listSessions('project-1');
      client.sessionError = new OpenCodeError(OpenCodeErrorKind.Timeout, 'timeout');
      expect(await isSelectedSessionGone(service, 'ses_old')).assertFalse();
      client.sessionError = new OpenCodeError(OpenCodeErrorKind.Connection, 'refused');
      expect(await isSelectedSessionGone(service, 'ses_old')).assertFalse();
      client.sessionError = new OpenCodeError(OpenCodeErrorKind.Server, 'HTTP 500', 500);
      expect(await isSelectedSessionGone(service, 'ses_old')).assertFalse();
    });
  });
}
