import { OpenCodeErrorKind } from '../network/OpenCodeError';

/**
 * Shared UI hint for list/create failures (M3). Reuses the wording established
 * on the server configuration page so the same failure reads the same way
 * everywhere in the app.
 */
export function errorMessageFor(kind: OpenCodeErrorKind, statusCode: number): Resource {
  switch (kind) {
    case OpenCodeErrorKind.Unauthorized:
      return $r('app.string.status_auth_failed');
    case OpenCodeErrorKind.Connection:
      return $r('app.string.status_connection_failed');
    case OpenCodeErrorKind.Timeout:
      return $r('app.string.status_timeout');
    case OpenCodeErrorKind.Config:
      return $r('app.string.status_config_error');
    case OpenCodeErrorKind.NotFound:
      return $r('app.string.status_not_found');
    case OpenCodeErrorKind.InvalidRequest:
      return $r('app.string.status_invalid_request');
    case OpenCodeErrorKind.Forbidden:
      return $r('app.string.status_forbidden');
    case OpenCodeErrorKind.Conflict:
      return $r('app.string.status_conflict');
    case OpenCodeErrorKind.RateLimited:
      return $r('app.string.status_rate_limited');
    case OpenCodeErrorKind.ServerUnavailable:
      return $r('app.string.status_server_unavailable', `${statusCode}`);
    case OpenCodeErrorKind.Server:
      return $r('app.string.status_server_error', `${statusCode}`);
    case OpenCodeErrorKind.Protocol:
      return $r('app.string.status_protocol_error_generic');
    default:
      return $r('app.string.status_unknown_error_generic');
  }
}
