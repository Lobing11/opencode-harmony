import fs from 'node:fs';
import process from 'node:process';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseConfig, usage } from './config.ts';
import { createBridgeHttpsServer } from './server.ts';
import type { ServerRuntime } from './server.ts';
import { FileService } from './fs.ts';
import type { RootConfig } from './fs.ts';
import { PairingService } from './pairing.ts';
import { TransferService } from './transfers.ts';
import { ensureTlsMaterial, formatFingerprintGroups } from './tls.ts';

function loadRoots(rootsJson: string | undefined, dataDir: string): RootConfig[] {
  if (rootsJson !== undefined && rootsJson.trim().length > 0) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(rootsJson);
    } catch (error) {
      throw new Error('--roots/BRIDGE_ROOTS must be valid JSON');
    }
    if (!Array.isArray(parsed)) {
      throw new Error('--roots/BRIDGE_ROOTS must be a JSON array');
    }
    const roots: RootConfig[] = [];
    for (const item of parsed as Array<Record<string, unknown>>) {
      if (item === null || typeof item !== 'object' || typeof item.id !== 'string' || typeof item.name !== 'string'
        || typeof item.path !== 'string' || item.id.length === 0 || item.name.length === 0 || item.path.length === 0) {
        throw new Error('Each allowed root needs id, name and path');
      }
      roots.push({ id: item.id, name: item.name, path: path.resolve(item.path), readOnly: item.readOnly === true });
    }
    if (roots.length === 0) {
      throw new Error('--roots/BRIDGE_ROOTS must contain at least one root');
    }
    return roots;
  }
  const downloadsRootDir = path.join(dataDir, 'files');
  fs.mkdirSync(downloadsRootDir, { recursive: true });
  return [{ id: 'downloads', name: 'Downloads', path: downloadsRootDir, readOnly: false }];
}

const args: string[] = process.argv.slice(2);
if (args.includes('--help') || args.includes('-h')) {
  console.log(usage());
  process.exit(0);
}

let config;
try {
  config = parseConfig(args, process.env);
} catch (error) {
  console.error(String(error instanceof Error ? error.message : error));
  console.error(usage());
  process.exit(2);
}

const here = path.dirname(fileURLToPath(import.meta.url));
const dataDir = config.dataDir && config.dataDir.length > 0 ? path.resolve(config.dataDir) : path.resolve(here, '..', 'data');
const logFilePath = config.logFile && config.logFile.length > 0 ? path.resolve(config.logFile) : path.join(dataDir, 'server.log');
try {
  fs.mkdirSync(path.dirname(logFilePath), { recursive: true });
} catch (error) {
  // log directory creation is best-effort
}

function writeLogLine(line: string): void {
  console.log(line);
  try {
    fs.appendFileSync(logFilePath, line + '\n');
  } catch (error) {
    // logging must never crash the service
  }
}

let tls;
let pairing;
let fileService;
let server;
try {
  tls = ensureTlsMaterial(dataDir, config.certPath || undefined, config.keyPath || undefined, config.regenerateCert === true);
  pairing = new PairingService({ statePath: path.join(dataDir, 'state.json') });
  const roots = loadRoots(config.roots, dataDir);
  fileService = new FileService(roots);
  const transferService = new TransferService(fileService);
  const runtime: ServerRuntime = {
    pairing: pairing,
    certPem: tls.certPem,
    certFingerprint: tls.fingerprint,
    bridgeName: os.hostname(),
    roots: roots,
    fileService: fileService,
    transferService: transferService,
    logger: (line: string) => {
      writeLogLine(line);
    },
    ui: (text: string) => {
      // Pairing QR/code is interactive console output only; it is never persisted to the log file.
      console.log(text);
    }
  };
  server = createBridgeHttpsServer(config, tls, runtime);
} catch (error) {
  console.error('Bridge startup failed: ' + String(error instanceof Error ? error.message : error));
  process.exit(1);
}

server.on('error', (error) => {
  console.error('Bridge listen error: ' + String(error instanceof Error ? error.message : error));
  process.exit(1);
});

server.listen(config.port, config.host, () => {
  const address = server.address();
  const port = address !== null && typeof address === 'object' ? address.port : config.port;
  const memory = process.memoryUsage();
  writeLogLine(JSON.stringify({
    time: new Date().toISOString(),
    level: 'info',
    event: 'listening',
    host: config.host,
    port: port,
    version: config.version,
    protocolVersion: config.protocolVersion,
    tls: true,
    certFingerprint: tls.fingerprint,
    certGenerated: tls.generated,
    certPath: tls.certPath,
    dataDir: dataDir,
    roots: fileService.getRootInfos(),
    startupMs: Math.round(performance.now()),
    rssKb: Math.round(memory.rss / 1024),
    heapUsedKb: Math.round(memory.heapUsed / 1024)
  }));
  console.log('Certificate fingerprint (SHA-256): ' + formatFingerprintGroups(tls.fingerprint));
});

let closing = false;
function shutdown(signal: string): void {
  if (closing) {
    return;
  }
  closing = true;
  writeLogLine(JSON.stringify({ time: new Date().toISOString(), level: 'info', event: 'shutdown', signal: signal }));
  server.close(() => {
    process.exit(0);
  });
  setTimeout(() => {
    process.exit(1);
  }, 2000).unref();
}

process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
