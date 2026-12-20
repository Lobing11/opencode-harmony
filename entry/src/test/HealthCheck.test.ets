import { describe, it, expect } from '@ohos/hypium';
import { OpenCodeError, OpenCodeErrorKind } from '../main/ets/network/OpenCodeError';
import { ServerInfo } from '../main/ets/models/ServerInfo';
import {
  HEALTH_CHECK_TIMEOUT_MS,
  HealthCheckResult,
  HealthCheckService,
  SERVER_INFO_PATH,
  ServerInfoClient
} from '../main/ets/services/HealthCheckService';

class FakeInfoClient implements ServerInfoClient {
  info: ServerInfo | null = {
    version: '2.6.4',
    pid: 1234,
    hostname: 'dev-pc',
    urls: ['http://127.0.0.1:4096'],
    paths: { tmp: '/tmp' },
    capabilities: { persistentPty: true }
  };
  error: OpenCodeError | undefined = undefined;
  unexpected: boolean = false;

  async getServerInfo(): Promise<ServerInfo | null> {
    if (this.unexpected) {
      throw new Error('unexpected');
    }
    if (this.error !== undefined) {
      throw this.error;
    }
    return this.info;
  }
}

async function checkWith(client: ServerInfoClient): Promise<HealthCheckResult> {
  const service: HealthCheckService = new HealthCheckService(client);
  return await service.check();
}

export default function healthCheckTest() {
  describe('healthCheck', () => {
    it('targets /api/info with a short timeout', 0, () => {
      expect(SERVER_INFO_PATH).assertEqual('/api/info');
      expect(HEALTH_CHECK_TIMEOUT_MS).assertEqual(5000);
    });

    it('reports connected with the server version', 0, async () => {
      const result: HealthCheckResult = await checkWith(new FakeInfoClient());
      expect(result.isConnected).assertTrue();
      expect(result.version).assertEqual('2.6.4');
      expect(result.statusCode).assertEqual(200);
    });

    it('accepts a ServerInfo with optional fields omitted', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.info = { version: '2.6.4', pid: 0, urls: [], paths: { tmp: '/tmp' } };
      const result: HealthCheckResult = await checkWith(client);
      expect(result.isConnected).assertTrue();
      expect(result.version).assertEqual('2.6.4');
    });

    it('treats a response without a version as a protocol error', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.info = { version: '', pid: 1234, urls: [], paths: { tmp: '/tmp' } };
      const empty: HealthCheckResult = await checkWith(client);
      expect(empty.isConnected).assertFalse();
      expect(empty.errorKind).assertEqual(OpenCodeErrorKind.Protocol);
      client.info = null;
      const missing: HealthCheckResult = await checkWith(client);
      expect(missing.errorKind).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('classifies a 401 as unauthorized', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.error = new OpenCodeError(
        OpenCodeErrorKind.Unauthorized, 'HTTP 401', 401, 'UnauthorizedError', 'Authentication required'
      );
      const result: HealthCheckResult = await checkWith(client);
      expect(result.isConnected).assertFalse();
      expect(result.errorKind).assertEqual(OpenCodeErrorKind.Unauthorized);
      expect(result.statusCode).assertEqual(401);
      expect(result.serverMessage).assertEqual('Authentication required');
    });

    it('classifies a 400 as an invalid request', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.InvalidRequest, 'HTTP 400', 400);
      const result: HealthCheckResult = await checkWith(client);
      expect(result.isConnected).assertFalse();
      expect(result.errorKind).assertEqual(OpenCodeErrorKind.InvalidRequest);
      expect(result.statusCode).assertEqual(400);
    });

    it('keeps connection, timeout and config failures apart', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.Connection, 'refused');
      expect((await checkWith(client)).errorKind).assertEqual(OpenCodeErrorKind.Connection);
      client.error = new OpenCodeError(OpenCodeErrorKind.Timeout, 'timeout');
      expect((await checkWith(client)).errorKind).assertEqual(OpenCodeErrorKind.Timeout);
      client.error = new OpenCodeError(OpenCodeErrorKind.Config, 'cleartext');
      expect((await checkWith(client)).errorKind).assertEqual(OpenCodeErrorKind.Config);
    });

    it('passes through other HTTP status kinds', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.NotFound, 'HTTP 404', 404);
      const notFound: HealthCheckResult = await checkWith(client);
      expect(notFound.errorKind).assertEqual(OpenCodeErrorKind.NotFound);
      expect(notFound.statusCode).assertEqual(404);
      client.error = new OpenCodeError(OpenCodeErrorKind.Server, 'HTTP 500', 500);
      expect((await checkWith(client)).errorKind).assertEqual(OpenCodeErrorKind.Server);
    });

    it('maps unexpected exceptions to unknown', 0, async () => {
      const client: FakeInfoClient = new FakeInfoClient();
      client.unexpected = true;
      const result: HealthCheckResult = await checkWith(client);
      expect(result.isConnected).assertFalse();
      expect(result.errorKind).assertEqual(OpenCodeErrorKind.Unknown);
    });
  });
}
