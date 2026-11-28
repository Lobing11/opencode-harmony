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
