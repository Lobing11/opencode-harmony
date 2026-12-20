export interface BridgeConfig {
  host: string;
  port: number;
  version: string;
  protocolVersion: string;
  dataDir?: string;
  certPath?: string;
  keyPath?: string;
  regenerateCert?: boolean;
  roots?: string;
  logFile?: string;
}

export const BRIDGE_VERSION = '0.1.0';
export const PROTOCOL_VERSION = '0.1';
export const DEFAULT_HOST = '0.0.0.0';
export const DEFAULT_PORT = 4098;

export function usage(): string {
  return [
    'OpenCode Harmony Bridge (Node.js/TypeScript, zero dependencies)',
    '',
    'Usage: node bridge/src/main.ts [options]',
    '',
    'Options / environment:',
    '  --host <addr>       Listen address (default 0.0.0.0, env BRIDGE_HOST)',
    '  --port <port>       Listen port 1-65535 (default 4098, env BRIDGE_PORT)',
    '  --data-dir <dir>    Data directory for certs and pairing state (default bridge/data, env BRIDGE_DATA_DIR)',
    '  --cert <file>       Use an existing PEM certificate instead of generating one (env BRIDGE_CERT)',
    '  --key <file>        Private key PEM matching --cert (env BRIDGE_KEY)',
    '  --regenerate-cert   Regenerate the self-signed certificate (requires openssl)',
    '  --roots <json>      Allowed roots JSON array [{id,name,path,readOnly?}] (env BRIDGE_ROOTS; default root downloads -> dataDir/files, upload dir Downloads)',
    '  --log-file <file>   Structured JSON log file (env BRIDGE_LOG_FILE; default <dataDir>/server.log; pairing QR/code stays console-only)',
    '  --help, -h          Show this help',
    '',
    'Endpoints:',
    '  GET  /health                    Lightweight health check',
    '  GET  /api/v1/info               Service identity, version, protocol version, capabilities',
    '  GET  /api/v1/pairing/cert       Bridge certificate PEM and SHA-256 fingerprint (public bootstrap)',
    '  POST /api/v1/pairing/start      Start pairing (loopback only; prints QR + 6-digit code)',
    '  POST /api/v1/pairing/verify     Exchange the 6-digit code for a device token (public while active)',
    '  *    /api/v1/*                  Other routes require Authorization: Bearer <device token>'
  ].join('\n');
}

function parsePortText(raw: string): number {
  const value = Number(raw);
  if (!Number.isInteger(value) || value < 1 || value > 65535) {
    throw new Error('Invalid port: ' + raw + ' (expected an integer in 1-65535)');
  }
  return value;
}

export function parseConfig(args: string[], env: Record<string, string | undefined>): BridgeConfig {
  let host = env.BRIDGE_HOST && env.BRIDGE_HOST.trim().length > 0 ? env.BRIDGE_HOST.trim() : DEFAULT_HOST;
  let port = env.BRIDGE_PORT && env.BRIDGE_PORT.trim().length > 0 ? parsePortText(env.BRIDGE_PORT.trim()) : DEFAULT_PORT;
  let dataDir = env.BRIDGE_DATA_DIR && env.BRIDGE_DATA_DIR.trim().length > 0 ? env.BRIDGE_DATA_DIR.trim() : '';
  let certPath = env.BRIDGE_CERT && env.BRIDGE_CERT.trim().length > 0 ? env.BRIDGE_CERT.trim() : '';
  let keyPath = env.BRIDGE_KEY && env.BRIDGE_KEY.trim().length > 0 ? env.BRIDGE_KEY.trim() : '';
  let regenerateCert = false;
  let roots = env.BRIDGE_ROOTS && env.BRIDGE_ROOTS.trim().length > 0 ? env.BRIDGE_ROOTS.trim() : '';
  let logFile = env.BRIDGE_LOG_FILE && env.BRIDGE_LOG_FILE.trim().length > 0 ? env.BRIDGE_LOG_FILE.trim() : '';
  let index = 0;
  while (index < args.length) {
    const arg = args[index];
    if (arg === '--host') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--host requires a value');
      }
      host = args[index + 1].trim();
      index += 2;
    } else if (arg === '--port') {
      if (index + 1 >= args.length) {
        throw new Error('--port requires a value');
      }
      port = parsePortText(args[index + 1].trim());
      index += 2;
    } else if (arg === '--data-dir') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--data-dir requires a value');
      }
      dataDir = args[index + 1].trim();
      index += 2;
    } else if (arg === '--cert') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--cert requires a value');
      }
      certPath = args[index + 1].trim();
      index += 2;
    } else if (arg === '--key') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--key requires a value');
      }
      keyPath = args[index + 1].trim();
      index += 2;
    } else if (arg === '--regenerate-cert') {
      regenerateCert = true;
      index += 1;
    } else if (arg === '--roots') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--roots requires a JSON value');
      }
      roots = args[index + 1].trim();
      index += 2;
    } else if (arg === '--log-file') {
      if (index + 1 >= args.length || args[index + 1].trim().length === 0) {
        throw new Error('--log-file requires a value');
      }
      logFile = args[index + 1].trim();
      index += 2;
    } else {
      throw new Error('Unknown argument: ' + arg + ' (use --help)');
    }
  }
  if ((certPath.length === 0) !== (keyPath.length === 0)) {
    throw new Error('--cert and --key must be provided together');
  }
  return {
    host: host,
    port: port,
    version: BRIDGE_VERSION,
    protocolVersion: PROTOCOL_VERSION,
    dataDir: dataDir,
    certPath: certPath,
    keyPath: keyPath,
    regenerateCert: regenerateCert,
    roots: roots,
    logFile: logFile
  };
}
