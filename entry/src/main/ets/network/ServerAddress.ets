/**
 * Server address handling for the OpenCode Server on the LAN.
 *
 * The address is a user setting (AGENTS.md rule 11): nothing here hardcodes a
 * host. Only the default port comes from the server contract.
 */
export const DEFAULT_PORT: number = 4096;

export function isValidPort(port: number): boolean {
  return port > 0 && port <= 65535 && Math.floor(port) === port;
}

function isAllDigits(text: string): boolean {
  if (text.length === 0) {
    return false;
  }
  for (let index = 0; index < text.length; index++) {
    const code: number = text.charCodeAt(index);
    if (code < 0x30 || code > 0x39) {
      return false;
    }
  }
  return true;
}

/**
 * Normalises whatever the user typed into `http://<host>:<port>`.
 *
 * Accepted: `192.168.1.50`, ` 192.168.1.50 `, `http://192.168.1.50/`,
 * `192.168.1.50:8080` (an explicit port in the address wins over the argument,
 * because pasting `ip:port` is a normal thing to do).
 *
 * The server is plain HTTP on a LAN, so a scheme other than `http` is rejected
 * instead of being silently rewritten.
 */
export function normalizeBaseUrl(address: string, port: number = DEFAULT_PORT): string {
  let host: string = address.trim();
  if (host.length === 0) {
    throw new Error('Server address must not be empty');
  }
  if (host.toLowerCase().startsWith('https://')) {
    throw new Error('HTTPS is not supported: the OpenCode Server is reached over plain HTTP on the LAN');
  }
  if (host.toLowerCase().startsWith('http://')) {
    host = host.substring('http://'.length);
  }
  if (host.startsWith('[')) {
    throw new Error('IPv6 addresses are not supported yet; use the IPv4 address of the PC');
  }

  // Strip trailing slashes before looking for a port, otherwise "host:4096/"
  // would be parsed as the port "4096/".
  while (host.endsWith('/')) {
    host = host.substring(0, host.length - 1);
  }

  let effectivePort: number = port;
  const separator: number = host.lastIndexOf(':');
  if (separator >= 0) {
    const portText: string = host.substring(separator + 1);
    if (portText.length > 0) {
      if (!isAllDigits(portText)) {
        throw new Error(`Invalid port in server address: ${portText}`);
      }
      effectivePort = Number.parseInt(portText, 10);
    }
    host = host.substring(0, separator);
  }

  if (host.length === 0) {
    throw new Error('Server address must contain a host');
  }
  if (!isValidPort(effectivePort)) {
    throw new Error(`Invalid port: ${effectivePort}`);
  }
  return `http://${host}:${effectivePort}`;
}

/**
 * Joins a base URL and an API path, with a leading slash on `path` optional.
 */
export function buildRequestUrl(baseUrl: string, path: string): string {
  const cleanPath: string = path.startsWith('/') ? path : `/${path}`;
  return `${baseUrl}${cleanPath}`;
}

/**
 * Form-level validation for the server configuration page (M1-3).
 *
 * These checks are stricter than `normalizeBaseUrl`: the form has separate
 * address / port / password fields, so the address must be a bare IPv4 literal
 * instead of a full URL. Each check returns an issue enum rather than a message
 * so the UI can map it to a localized string resource.
 */
export enum AddressIssue {
  None = 'none',
  Empty = 'empty',
  Ipv6Unsupported = 'ipv6Unsupported',
  HasScheme = 'hasScheme',
  ContainsPort = 'containsPort',
  InvalidIpv4 = 'invalidIpv4'
}

export enum PortIssue {
  None = 'none',
  Empty = 'empty',
  NotANumber = 'notANumber',
  OutOfRange = 'outOfRange'
}

export enum PasswordIssue {
  None = 'none',
  Empty = 'empty'
}

export interface ServerConfigInput {
  address: string;
  portText: string;
  password: string;
}

export interface ServerConfigValidation {
  addressIssue: AddressIssue;
  portIssue: PortIssue;
  passwordIssue: PasswordIssue;
}

/**
 * Strict dotted-quad IPv4 check: four decimal octets in 0-255, no leading
 * zeros (they are ambiguous and never what a user means here), no whitespace.
 */
export function isValidIpv4(text: string): boolean {
  const parts: string[] = text.split('.');
  if (parts.length !== 4) {
    return false;
  }
  for (let index = 0; index < parts.length; index++) {
    const part: string = parts[index];
    if (part.length === 0 || part.length > 3) {
      return false;
    }
    if (part.length > 1 && part.charCodeAt(0) === 0x30) {
      return false;
    }
    let value: number = 0;
    for (let position = 0; position < part.length; position++) {
      const code: number = part.charCodeAt(position);
      if (code < 0x30 || code > 0x39) {
        return false;
      }
      value = value * 10 + (code - 0x30);
    }
    if (value > 255) {
      return false;
    }
  }
  return true;
}

/**
 * Validates the address field. Recognises the mistakes users actually make
 * when copying from a terminal (`http://`, `ip:port`, IPv6) so each gets a
 * specific hint instead of a generic "invalid IP".
 */
export function validateAddress(text: string): AddressIssue {
  const trimmed: string = text.trim();
  if (trimmed.length === 0) {
    return AddressIssue.Empty;
  }
  const lower: string = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return AddressIssue.HasScheme;
  }
  if (trimmed.startsWith('[')) {
    return AddressIssue.Ipv6Unsupported;
  }
  const firstColon: number = trimmed.indexOf(':');
  if (firstColon >= 0) {
    if (firstColon !== trimmed.lastIndexOf(':')) {
      return AddressIssue.Ipv6Unsupported;
    }
    const hostPart: string = trimmed.substring(0, firstColon);
    const portPart: string = trimmed.substring(firstColon + 1);
    if (isValidIpv4(hostPart) && (portPart.length === 0 || isAllDigits(portPart))) {
      return AddressIssue.ContainsPort;
    }
    return AddressIssue.InvalidIpv4;
  }
  return isValidIpv4(trimmed) ? AddressIssue.None : AddressIssue.InvalidIpv4;
}

export function validatePortText(text: string): PortIssue {
  const trimmed: string = text.trim();
  if (trimmed.length === 0) {
    return PortIssue.Empty;
  }
  if (!isAllDigits(trimmed)) {
    return PortIssue.NotANumber;
  }
  const value: number = Number.parseInt(trimmed, 10);
  if (!isValidPort(value)) {
    return PortIssue.OutOfRange;
  }
  return PortIssue.None;
}

/**
 * Only checks that a password was entered. The value itself is never trimmed
 * or altered here; it is passed to Basic Auth exactly as typed.
 */
export function validatePassword(password: string): PasswordIssue {
  return password.trim().length === 0 ? PasswordIssue.Empty : PasswordIssue.None;
}

export function validateServerConfig(input: ServerConfigInput): ServerConfigValidation {
  return {
    addressIssue: validateAddress(input.address),
    portIssue: validatePortText(input.portText),
    passwordIssue: validatePassword(input.password)
  };
}
