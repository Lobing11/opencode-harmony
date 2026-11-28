import { encodeUtf8 } from '../utils/utf8';
import { encodeBase64 } from '../utils/base64';

/**
 * The OpenCode Server expects HTTP Basic auth with a fixed username.
 * See AGENTS.md: "Auth is HTTP Basic. The username is always `opencode`."
 */
export const OPENCODE_USERNAME: string = 'opencode';

const BASIC_SCHEME: string = 'Basic ';

/**
 * Builds the `Authorization` header value for `username:password`.
 *
 * The credential is UTF-8 encoded before Base64, so non-ASCII passwords work.
 */
export function buildAuthorizationHeader(username: string, password: string): string {
  if (username.length === 0) {
    throw new Error('Basic auth username must not be empty');
  }
  const credential: string = `${username}:${password}`;
  return BASIC_SCHEME + encodeBase64(encodeUtf8(credential));
}

/**
 * Builds the `Authorization` header for the OpenCode Server (username is fixed).
 * The password is user supplied and must never be logged or persisted in clear text.
 */
export function buildCredentialHeader(password: string): string {
  return buildAuthorizationHeader(OPENCODE_USERNAME, password);
}

/**
 * The exact header set handed to `@ohos.net.http`.
 *
 * Kept here (and not inline in the client) so the object the transport sends is
 * covered by unit tests rather than assembled in an untested corner.
 */
export function buildRequestHeaders(password: string): Record<string, string> {
  return {
    'Authorization': buildCredentialHeader(password),
    'Accept': 'application/json',
    'Content-Type': 'application/json'
  };
}
