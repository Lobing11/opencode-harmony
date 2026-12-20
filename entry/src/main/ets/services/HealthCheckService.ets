import { OpenCodeClient } from '../network/OpenCodeClient';
import { OpenCodeError, OpenCodeErrorKind } from '../network/OpenCodeError';
import { ServerInfo } from '../models/ServerInfo';

export const SERVER_INFO_PATH: string = '/api/info';
export const HEALTH_CHECK_TIMEOUT_MS: number = 5000;

/**
 * Minimal transport view used by the health check. Kept small so host-side
 * tests can substitute a fake without touching the device HTTP stack.
 */
export interface ServerInfoClient {
  getServerInfo(): Promise<ServerInfo | null>;
}

class OpenCodeServerInfoClient implements ServerInfoClient {
  private readonly client: OpenCodeClient;

  constructor(address: string, port: number, password: string) {
    this.client = new OpenCodeClient({
      address: address,
      port: port,
      password: password,
      connectTimeoutMs: HEALTH_CHECK_TIMEOUT_MS,
      readTimeoutMs: HEALTH_CHECK_TIMEOUT_MS
    });
  }

  async getServerInfo(): Promise<ServerInfo | null> {
    return this.client.getJson<ServerInfo>(SERVER_INFO_PATH);
  }
}

export class HealthCheckResult {
  readonly isConnected: boolean;
  readonly version: string;
  readonly errorKind: OpenCodeErrorKind;
  readonly statusCode: number;
  readonly serverMessage: string;

  private constructor(
    isConnected: boolean,
    version: string,
    errorKind: OpenCodeErrorKind,
    statusCode: number,
    serverMessage: string
  ) {
    this.isConnected = isConnected;
    this.version = version;
    this.errorKind = errorKind;
    this.statusCode = statusCode;
    this.serverMessage = serverMessage;
  }

  static connected(version: string): HealthCheckResult {
    return new HealthCheckResult(true, version, OpenCodeErrorKind.Unknown, 200, '');
  }

  static failed(kind: OpenCodeErrorKind, statusCode: number, serverMessage: string = ''): HealthCheckResult {
    return new HealthCheckResult(false, '', kind, statusCode, serverMessage);
  }
}

/**
 * Health check against `GET /api/info` on the configured OpenCode Server.
 * Never throws for network/server failures: every outcome is a typed
 * HealthCheckResult so callers only decode which message to show.
 */
export class HealthCheckService {
  private readonly client: ServerInfoClient;

  constructor(client: ServerInfoClient) {
    this.client = client;
  }

  /** Service bound to a user-supplied server, with short health-check timeouts. */
  static forServer(address: string, port: number, password: string): HealthCheckService {
    return new HealthCheckService(new OpenCodeServerInfoClient(address, port, password));
  }

  async check(): Promise<HealthCheckResult> {
    try {
      const info: ServerInfo | null = await this.client.getServerInfo();
      if (info === null || info === undefined) {
        return HealthCheckResult.failed(OpenCodeErrorKind.Protocol, 0);
      }
      const version: string | undefined = info.version;
      if (typeof version !== 'string' || version.trim().length === 0) {
        return HealthCheckResult.failed(OpenCodeErrorKind.Protocol, 0);
      }
      return HealthCheckResult.connected(version.trim());
    } catch (error) {
      if (error instanceof OpenCodeError) {
        return HealthCheckResult.failed(error.kind, error.statusCode, error.serverMessage);
      }
      return HealthCheckResult.failed(OpenCodeErrorKind.Unknown, 0);
    }
  }
}
