/**
 * Error model for the OpenCode transport layer.
 *
 * Every failure is classified so the UI can say something useful instead of
 * "request failed". Classification is a pure function, which keeps it testable
 * without a device:
 *   - HTTP status        -> Unauthorized / InvalidRequest / NotFound / Server
 *   - BusinessError code -> Timeout / Connection / Config / Protocol
 */
export enum OpenCodeErrorKind {
  /** 401: wrong password (or the server is not the one the user thinks). */
  Unauthorized = 'unauthorized',
  /** 400: the server rejected the request as invalid (InvalidRequestError). */
  InvalidRequest = 'invalidRequest',
  /** 404: route does not exist on this server version. */
  NotFound = 'notFound',
  /** Other 4xx/5xx responses. */
  Server = 'server',
  /** Read or connect timeout. */
  Timeout = 'timeout',
  /** Refused connection, unreachable host, dropped transfer. */
  Connection = 'connection',
  /** Misconfiguration: empty address, bad port, missing INTERNET permission. */
  Config = 'config',
  /** The peer answered, but not with the shape we expect. */
  Protocol = 'protocol',
  /** Anything we could not attribute. */
  Unknown = 'unknown'
}

export class OpenCodeError extends Error {
  readonly kind: OpenCodeErrorKind;
  readonly statusCode: number;

  constructor(kind: OpenCodeErrorKind, message: string, statusCode: number = 0) {
    super(message);
    this.name = 'OpenCodeError';
    this.kind = kind;
    this.statusCode = statusCode;
  }
}

export function kindForStatus(status: number): OpenCodeErrorKind {
  if (status === 400) {
    return OpenCodeErrorKind.InvalidRequest;
  }
  if (status === 401) {
    return OpenCodeErrorKind.Unauthorized;
  }
  if (status === 404) {
    return OpenCodeErrorKind.NotFound;
  }
  if (status >= 400) {
    return OpenCodeErrorKind.Server;
  }
  return OpenCodeErrorKind.Unknown;
}

/**
 * Maps `@ohos.net.http` BusinessError codes; the comments quote the SDK
 * (@ohos.net.http.d.ts, API 26), except where marked as observed on device.
 */
export function kindForHttpCode(code: number): OpenCodeErrorKind {
  // 2300028 Operation timeout
  if (code === 2300028) {
    return OpenCodeErrorKind.Timeout;
  }
  // 2300997 "Cleartext traffic not permitted".
  // Not listed in the SDK's @throws block: observed on device (HarmonyOS 7.0 / API 26)
  // when network_config.json denies cleartext for the target host. This is a
  // configuration problem, not a network one, and the user cannot fix it from the UI.
  if (code === 2300997) {
    return OpenCodeErrorKind.Config;
  }
  // 2300005 Failed to resolve the proxy name / 2300006 host name
  // 2300007 Failed to connect to the server
  // 2300055 Failed to send data to the peer / 2300056 Failed to receive data
  if (code === 2300005 || code === 2300006 || code === 2300007 || code === 2300055 || code === 2300056) {
    return OpenCodeErrorKind.Connection;
  }
  // 201 Permission denied (ohos.permission.INTERNET missing) / 401 Parameter error
  // 2300003 Invalid URL format
  if (code === 201 || code === 401 || code === 2300003) {
    return OpenCodeErrorKind.Config;
  }
  // 2300008 Invalid server response / 2300018 Partial file / 2300052 Server returned nothing
  if (code === 2300008 || code === 2300018 || code === 2300052) {
    return OpenCodeErrorKind.Protocol;
  }
  return OpenCodeErrorKind.Unknown;
}
