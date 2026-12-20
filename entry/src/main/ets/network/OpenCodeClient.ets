import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { buildRequestHeaders } from './BasicAuth';
import { buildRequestUrl, DEFAULT_PORT, normalizeBaseUrl } from './ServerAddress';
import {
  kindForHttpCode,
  kindForStatus,
  OpenCodeError,
  OpenCodeErrorKind,
  parseServerErrorBody,
  ServerErrorDetail
} from './OpenCodeError';
import { EventStreamClient, EventStreamConnection } from './EventStreamClient';

/**
 * Connection settings for one OpenCode Server. Every field is user supplied
 * (AGENTS.md rule 11); nothing is hardcoded except the default port.
 */
export interface OpenCodeClientOptions {
  /** IPv4 address or host name of the PC running `opencode serve`. */
  address: string;
  /** Value of `OPENCODE_PASSWORD` on the PC. */
  password: string;
  /** Defaults to 4096, the port `opencode serve` listens on. */
  port?: number;
  connectTimeoutMs?: number;
  readTimeoutMs?: number;
}

const DEFAULT_CONNECT_TIMEOUT_MS: number = 8000;
const DEFAULT_READ_TIMEOUT_MS: number = 30000;

/**
 * Transport for the OpenCode HTTP API.
 *
 * Responsibilities, and only these:
 *   - build the request URL from a user setting
 *   - attach HTTP Basic auth
 *   - turn responses and failures into typed results / OpenCodeError
 *
 * It deliberately knows no business rules: callers (`services/`) decide what
 * `/api/info` or `/api/session` mean. Streaming lives in the SSE client (M4),
 * not here.
 */
export class OpenCodeClient {
  private readonly baseUrl: string;
  private readonly headers: Record<string, string>;
  private readonly connectTimeoutMs: number;
  private readonly readTimeoutMs: number;

  constructor(options: OpenCodeClientOptions) {
    const port: number = options.port === undefined ? DEFAULT_PORT : options.port;
    this.baseUrl = normalizeBaseUrl(options.address, port);
    this.connectTimeoutMs = options.connectTimeoutMs === undefined
      ? DEFAULT_CONNECT_TIMEOUT_MS
      : options.connectTimeoutMs;
    this.readTimeoutMs = options.readTimeoutMs === undefined
      ? DEFAULT_READ_TIMEOUT_MS
      : options.readTimeoutMs;
    this.headers = buildRequestHeaders(options.password);
  }

  /** Normalised `http://host:port`, useful for diagnostics without the password. */
  getBaseUrl(): string {
    return this.baseUrl;
  }

  async getJson<T>(path: string): Promise<T> {
    return this.requestJson<T>(http.RequestMethod.GET, path, '');
  }

  async postJson<T>(path: string, body: string): Promise<T> {
    return this.requestJson<T>(http.RequestMethod.POST, path, body);
  }

  /**
   * Opens a long-lived SSE stream (e.g. `/api/event`) with the same base URL
   * and Basic credentials. The caller owns the returned connection's lifetime
   * (start/stop) and always stops it when the consumer goes away.
   */
  openEventStream(path: string): EventStreamConnection {
    const url: string = buildRequestUrl(this.baseUrl, path);
    return new EventStreamClient(url, this.headers, this.connectTimeoutMs);
  }

  private async requestJson<T>(method: http.RequestMethod, path: string, body: string): Promise<T> {
    const url: string = buildRequestUrl(this.baseUrl, path);
    const options: http.HttpRequestOptions = {
      method: method,
      header: this.headers,
      connectTimeout: this.connectTimeoutMs,
      readTimeout: this.readTimeoutMs,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false
    };
    if (body.length > 0) {
      options.extraData = body;
    }

    const httpRequest: http.HttpRequest = http.createHttp();
    try {
      let response: http.HttpResponse;
      try {
        response = await httpRequest.request(url, options);
      } catch (error) {
        throw toTransportError(error as Object);
      }

      const status: number = response.responseCode;
      if (status < 200 || status >= 300) {
        const detail: ServerErrorDetail = parseServerErrorBody(response.result);
        const message: string = detail.message.length > 0
          ? detail.message
          : `OpenCode Server responded with HTTP ${status}`;
        throw new OpenCodeError(kindForStatus(status), message, status, detail.tag, detail.message);
      }
      return parseJson<T>(response.result);
    } finally {
      httpRequest.destroy();
    }
  }
}

/**
 * `@ohos.net.http` returns `string | Object | ArrayBuffer`; anything other than
 * a string means the response was not text and cannot be parsed as JSON.
 */
function parseJson<T>(result: string | Object | ArrayBuffer): T {
  if (typeof result !== 'string' || result.length === 0) {
    throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Empty or non-text response body');
  }
  try {
    return JSON.parse(result) as T;
  } catch (error) {
    throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Response is not valid JSON');
  }
}

/**
 * Turns a thrown `BusinessError` into an OpenCodeError with a stable kind.
 */
function toTransportError(error: Object): OpenCodeError {
  const businessError: BusinessError = error as BusinessError;
  const code: number = businessError.code;
  const message: string = businessError.message !== undefined && businessError.message !== ''
    ? businessError.message
    : 'Network request failed';
  return new OpenCodeError(kindForHttpCode(code), message);
}
