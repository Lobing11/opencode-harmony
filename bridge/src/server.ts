import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import os from 'node:os';
import type { BridgeConfig } from './config.ts';
import { BridgeError } from './errors.ts';
import { FileService } from './fs.ts';
import type { RootConfig } from './fs.ts';
import { PairingService } from './pairing.ts';
import type { PairingStartResult, VerifyMeta } from './pairing.ts';
import { MAX_CHUNK_BYTES, TransferService } from './transfers.ts';
import type { TlsMaterial } from './tls.ts';
import { collectLanIpv4Addresses, formatFingerprintGroups } from './tls.ts';
import { renderQrAscii } from './qr.ts';

const SERVICE_ID = 'opencode-harmony-bridge';
const CAPABILITIES = ['health', 'pairing', 'fs', 'transfers'];

export interface ServerRuntime {
  pairing: PairingService;
  certPem: string | null;
  certFingerprint: string;
  bridgeName: string;
  roots: RootConfig[];
  fileService: FileService;
  transferService: TransferService;
  logger: (line: string) => void;
  ui: (text: string) => void;
}

export function createDefaultRuntime(config: BridgeConfig): ServerRuntime {
  const fileService = new FileService([]);
  return {
    pairing: new PairingService(),
    certPem: null,
    certFingerprint: '',
    bridgeName: os.hostname(),
    roots: [],
    fileService: fileService,
    transferService: new TransferService(fileService),
    logger: (line: string) => {
      console.log(line);
    },
    ui: (text: string) => {
      console.log(text);
    }
  };
}

interface InfoPayload {
  service: string;
  name: string;
  version: string;
  protocolVersion: string;
  status: string;
  capabilities: string[];
  uptimeSeconds: number;
  time: string;
}

interface HealthPayload {
  status: string;
  uptimeSeconds: number;
}

type JsonBodyResult = { ok: true; value: Record<string, unknown> } | { ok: false; kind: 'too_large' | 'invalid_json' };

function sendJson(res: http.ServerResponse, status: number, payload: Object): void {
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store'
  });
  res.end(body);
}

function sendError(res: http.ServerResponse, status: number, code: string, message: string, retryable: boolean,
  details?: Record<string, unknown>): void {
  const error: Record<string, unknown> = { code: code, message: message, retryable: retryable };
  if (details !== undefined) {
    error.details = details;
  }
  sendJson(res, status, { error: error });
}

function logAccess(runtime: ServerRuntime, method: string, path: string, status: number, startedAt: number): void {
  runtime.logger(JSON.stringify({
    time: new Date().toISOString(),
    level: 'info',
    event: 'request',
    method: method,
    path: path,
    status: status,
    durationMs: Date.now() - startedAt
  }));
}

export function isLoopbackAddress(address: string | undefined): boolean {
  if (address === undefined || address.length === 0) {
    return false;
  }
  const normalized = address.startsWith('::ffff:') ? address.substring(7) : address;
  return normalized === '127.0.0.1' || normalized === '::1' || normalized.startsWith('127.');
}

function readJsonBody(req: http.IncomingMessage, maxBytes: number): Promise<JsonBodyResult> {
  return new Promise<JsonBodyResult>((resolve: (value: JsonBodyResult) => void) => {
    const chunks: Buffer[] = [];
    let size = 0;
    let finished = false;
    req.on('data', (chunk: Buffer) => {
      if (finished) {
        return;
      }
      size += chunk.length;
      if (size > maxBytes) {
        finished = true;
        resolve({ ok: false, kind: 'too_large' });
        req.resume();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (finished) {
        return;
      }
      finished = true;
      const text = Buffer.concat(chunks).toString('utf8').trim();
      if (text.length === 0) {
        resolve({ ok: true, value: {} });
        return;
      }
      try {
        const parsed = JSON.parse(text);
        if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
          resolve({ ok: false, kind: 'invalid_json' });
          return;
        }
        resolve({ ok: true, value: parsed as Record<string, unknown> });
      } catch (error) {
        resolve({ ok: false, kind: 'invalid_json' });
      }
    });
    req.on('error', () => {
      if (!finished) {
        finished = true;
        resolve({ ok: false, kind: 'invalid_json' });
      }
    });
  });
}

type RawBodyResult = { ok: true; buffer: Buffer } | { ok: false; kind: 'too_large' };

function readBinaryBody(req: http.IncomingMessage, maxBytes: number): Promise<RawBodyResult> {
  return new Promise<RawBodyResult>((resolve: (value: RawBodyResult) => void) => {
    const chunks: Buffer[] = [];
    let size = 0;
    let finished = false;
    req.on('data', (chunk: Buffer) => {
      if (finished) {
        return;
      }
      size += chunk.length;
      if (size > maxBytes) {
        finished = true;
        resolve({ ok: false, kind: 'too_large' });
        req.resume();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (finished) {
        return;
      }
      finished = true;
      resolve({ ok: true, buffer: Buffer.concat(chunks) });
    });
    req.on('error', () => {
      if (!finished) {
        finished = true;
        resolve({ ok: true, buffer: Buffer.concat(chunks) });
      }
    });
  });
}

async function handleAuthedRoute(req: http.IncomingMessage, res: http.ServerResponse, method: string, path: string,
  runtime: ServerRuntime, finish: FinishFn): Promise<void> {
  let url: URL;
  try {
    url = new URL(req.url ?? '/', 'http://127.0.0.1');
  } catch (error) {
    sendError(res, 400, 'bad_request', 'Malformed request URL', false);
    finish(400);
    return;
  }
  const query = url.searchParams;
  try {
    if (path === '/api/v1/fs/roots') {
      if (method !== 'GET') {
        sendError(res, 405, 'method_not_allowed', 'Use GET for /api/v1/fs/roots', false);
        finish(405);
        return;
      }
      sendJson(res, 200, { data: runtime.fileService.getRootInfos() });
      finish(200);
      return;
    }
    if (path === '/api/v1/fs/list') {
      if (method !== 'GET') {
        sendError(res, 405, 'method_not_allowed', 'Use GET for /api/v1/fs/list', false);
        finish(405);
        return;
      }
      const listResult = runtime.fileService.list(query.get('root'), query.get('path') === null ? '' : query.get('path'),
        query.get('cursor'), query.get('limit'));
      sendJson(res, 200, { data: listResult.entries, cursor: listResult.cursor });
      finish(200);
      return;
    }
    if (path === '/api/v1/fs/stat') {
      if (method !== 'GET') {
        sendError(res, 405, 'method_not_allowed', 'Use GET for /api/v1/fs/stat', false);
        finish(405);
        return;
      }
      const statResult = runtime.fileService.stat(query.get('root'), query.get('path'));
      sendJson(res, 200, { data: statResult });
      finish(200);
      return;
    }
    if (path === '/api/v1/transfers') {
      if (method !== 'POST') {
        sendError(res, 405, 'method_not_allowed', 'Use POST for /api/v1/transfers', false);
        finish(405);
        return;
      }
      const body = await readJsonBody(req, 65536);
      if (!body.ok) {
        sendError(res, 400, 'bad_request', body.kind === 'too_large' ? 'Request body is too large' : 'Request body must be a JSON object', false);
        finish(400);
        return;
      }
      const created = runtime.transferService.create(body.value);
      sendJson(res, 200, { data: created });
      finish(200);
      return;
    }
    if (path.startsWith('/api/v1/transfers/')) {
      const rest = path.substring('/api/v1/transfers/'.length);
      const parts = rest.split('/');
      const transferId = parts[0];
      if (transferId.length === 0) {
        sendError(res, 404, 'transfer_not_found', 'Transfer not found', false);
        finish(404);
        return;
      }
      if (parts.length === 1) {
        if (method === 'GET') {
          sendJson(res, 200, { data: runtime.transferService.get(transferId) });
          finish(200);
          return;
        }
        if (method === 'DELETE') {
          const retainRaw = query.get('retainPart');
          const retain = retainRaw === 'true' || retainRaw === '1';
          const canceled = runtime.transferService.cancel(transferId, retain);
          sendJson(res, 200, { data: canceled });
          finish(200);
          return;
        }
        sendError(res, 405, 'method_not_allowed', 'Use GET or DELETE for a transfer', false);
        finish(405);
        return;
      }
      const action = parts[1];
      if (parts.length === 2 && action === 'chunk') {
        if (method !== 'PUT') {
          sendError(res, 405, 'method_not_allowed', 'Use PUT for transfer chunks', false);
          finish(405);
          return;
        }
        const raw = await readBinaryBody(req, MAX_CHUNK_BYTES);
        if (!raw.ok) {
          sendError(res, 413, 'chunk_too_large', 'Chunk exceeds 4 MiB', false);
          finish(413);
          return;
        }
        const offsetParam = query.get('offset');
        const chunkResult = runtime.transferService.appendChunk(transferId, offsetParam === null ? undefined : offsetParam, raw.buffer);
        sendJson(res, 200, { data: chunkResult });
        finish(200);
        return;
      }
      if (parts.length === 2 && action === 'complete') {
        if (method !== 'POST') {
          sendError(res, 405, 'method_not_allowed', 'Use POST for transfer completion', false);
          finish(405);
          return;
        }
        const body = await readJsonBody(req, 16384);
        if (!body.ok) {
          sendError(res, 400, 'bad_request', body.kind === 'too_large' ? 'Request body is too large' : 'Request body must be a JSON object', false);
          finish(400);
          return;
        }
        const completed = runtime.transferService.complete(transferId, body.value);
        sendJson(res, 200, { data: completed });
        finish(200);
        return;
      }
      if (parts.length === 2 && action === 'content') {
        if (method !== 'GET') {
          sendError(res, 405, 'method_not_allowed', 'Use GET for transfer content', false);
          finish(405);
          return;
        }
        const info = runtime.transferService.getDownloadContent(transferId);
        let status = 200;
        let start = 0;
        let end = info.size > 0 ? info.size - 1 : 0;
        const rangeHeader = req.headers.range;
        if (typeof rangeHeader === 'string' && rangeHeader.trim().length > 0) {
          const match = /^bytes=([0-9]*)-([0-9]*)$/.exec(rangeHeader.trim());
          if (match === null || (match[1] === '' && match[2] === '')) {
            throw new BridgeError(416, 'range_not_satisfiable', 'Range header is invalid');
          }
          if (match[1] === '') {
            const suffix = Number(match[2]);
            if (!Number.isInteger(suffix) || suffix <= 0 || info.size === 0) {
              throw new BridgeError(416, 'range_not_satisfiable', 'Range is not satisfiable');
            }
            start = Math.max(0, info.size - suffix);
            end = info.size - 1;
          } else {
            start = Number(match[1]);
            end = match[2] === '' ? info.size - 1 : Number(match[2]);
          }
          if (!Number.isInteger(start) || !Number.isInteger(end) || start < 0 || start >= info.size || end < start) {
            throw new BridgeError(416, 'range_not_satisfiable', 'Range is not satisfiable');
          }
          if (end >= info.size) {
            end = info.size - 1;
          }
          status = 206;
        }
        const length = info.size === 0 ? 0 : end - start + 1;
        const headers: Record<string, string> = {
          'Content-Type': 'application/octet-stream',
          'Content-Length': String(length),
          'Accept-Ranges': 'bytes',
          'X-Content-SHA256': info.sha256,
          'Cache-Control': 'no-store'
        };
        if (status === 206) {
          headers['Content-Range'] = 'bytes ' + start + '-' + end + '/' + info.size;
        }
        res.writeHead(status, headers);
        if (info.size === 0) {
          res.end();
          finish(status);
          return;
        }
        const stream = fs.createReadStream(info.absPath, { start: start, end: end });
        stream.on('error', () => {
          res.destroy();
        });
        res.on('close', () => {
          stream.destroy();
          finish(status);
        });
        stream.pipe(res);
        return;
      }
      sendError(res, 404, 'not_found', 'Route not found', false);
      finish(404);
      return;
    }
    sendError(res, 404, 'not_found', 'Route not found', false);
    finish(404);
  } catch (error) {
    if (error instanceof BridgeError) {
      sendError(res, error.status, error.code, error.message, error.retryable, error.details);
      finish(error.status);
      return;
    }
    throw error;
  }
}

function authFailureReason(code: string): string {
  if (code === 'missing_token') {
    return 'missing';
  }
  if (code === 'invalid_token') {
    return 'invalid';
  }
  return 'rejected';
}

function pairingFailureReason(code: string): string {
  if (code === 'pairing_code_invalid') {
    return 'invalid';
  }
  if (code === 'pairing_code_expired') {
    return 'expired';
  }
  if (code === 'pairing_code_used') {
    return 'used';
  }
  if (code === 'pairing_not_active') {
    return 'not_active';
  }
  if (code === 'pairing_too_many_attempts') {
    return 'too_many_attempts';
  }
  if (code === 'device_limit_reached') {
    return 'device_limit';
  }
  return 'rejected';
}

function printPairingUi(runtime: ServerRuntime, started: PairingStartResult): void {
  const qrLines = renderQrAscii(started.qrPayload);
  const lines: string[] = [];
  lines.push('');
  lines.push('================ OpenCode Harmony pairing ================');
  lines.push('Scan this QR code in OpenCode Harmony, or enter the code manually:');
  lines.push('');
  for (const qrLine of qrLines) {
    lines.push(qrLine);
  }
  lines.push('');
  lines.push('Pairing code: ' + started.code);
  lines.push('Expires at:   ' + started.expiresAt + ' (' + started.ttlSeconds + 's)');
  lines.push('Host:port:    ' + started.host + ':' + started.port);
  lines.push('Fingerprint:  ' + formatFingerprintGroups(started.certFingerprint));
  lines.push('===========================================================');
  runtime.ui(lines.join('\n'));
}

type FinishFn = (status: number) => void;

async function handleRoute(req: http.IncomingMessage, res: http.ServerResponse, method: string, path: string,
  config: BridgeConfig, runtime: ServerRuntime, startedAt: number, finish: FinishFn): Promise<void> {
  if (path === '/health') {
    if (method !== 'GET') {
      sendError(res, 405, 'method_not_allowed', 'Use GET for /health', false);
      finish(405);
      return;
    }
    const health: HealthPayload = { status: 'ok', uptimeSeconds: Math.floor((Date.now() - startedAt) / 1000) };
    sendJson(res, 200, health);
    finish(200);
    return;
  }
  if (path === '/api/v1/info') {
    if (method !== 'GET') {
      sendError(res, 405, 'method_not_allowed', 'Use GET for /api/v1/info', false);
      finish(405);
      return;
    }
    const info: InfoPayload = {
      service: SERVICE_ID,
      name: 'OpenCode Harmony Bridge',
      version: config.version,
      protocolVersion: config.protocolVersion,
      status: 'ok',
      capabilities: CAPABILITIES,
      uptimeSeconds: Math.floor((Date.now() - startedAt) / 1000),
      time: new Date().toISOString()
    };
    sendJson(res, 200, info);
    finish(200);
    return;
  }
  if (path === '/api/v1/pairing/cert') {
    if (method !== 'GET') {
      sendError(res, 405, 'method_not_allowed', 'Use GET for /api/v1/pairing/cert', false);
      finish(405);
      return;
    }
    if (runtime.certPem === null) {
      sendError(res, 503, 'service_unavailable', 'TLS certificate is not available', true);
      finish(503);
      return;
    }
    sendJson(res, 200, { data: { certPem: runtime.certPem, fingerprint: runtime.certFingerprint } });
    finish(200);
    return;
  }
  if (path === '/api/v1/pairing/start') {
    if (method !== 'POST') {
      sendError(res, 405, 'method_not_allowed', 'Use POST for /api/v1/pairing/start', false);
      finish(405);
      return;
    }
    if (!isLoopbackAddress(req.socket.remoteAddress)) {
      sendError(res, 403, 'forbidden_admin', 'Pairing can only be started from the local PC', false);
      finish(403);
      return;
    }
    const body = await readJsonBody(req, 16384);
    if (!body.ok) {
      sendError(res, 400, 'bad_request', body.kind === 'too_large' ? 'Request body is too large' : 'Request body must be a JSON object', false);
      finish(400);
      return;
    }
    const value = body.value;
    let host = '';
    if (value.advertiseHost !== undefined) {
      const rawHost = value.advertiseHost;
      if (typeof rawHost !== 'string' || rawHost.trim().length === 0 || !/^[A-Za-z0-9.:-]+$/.test(rawHost.trim())) {
        sendError(res, 400, 'invalid_argument', 'advertiseHost must be a hostname or IP address', false);
        finish(400);
        return;
      }
      host = rawHost.trim();
    }
    let port = config.port;
    if (value.port !== undefined) {
      const rawPort = value.port;
      if (typeof rawPort !== 'number' || !Number.isInteger(rawPort) || rawPort < 1 || rawPort > 65535) {
        sendError(res, 400, 'invalid_argument', 'port must be an integer in 1-65535', false);
        finish(400);
        return;
      }
      port = rawPort;
    }
    if (host.length === 0) {
      const lan = collectLanIpv4Addresses();
      host = lan.length > 1 ? lan[1] : '127.0.0.1';
    }
    const started = runtime.pairing.startPairing({ host: host, port: port, certFingerprint: runtime.certFingerprint });
    printPairingUi(runtime, started);
    runtime.logger(JSON.stringify({ time: new Date().toISOString(), level: 'info', event: 'pairing_started', expiresAt: started.expiresAt }));
    sendJson(res, 200, { data: started });
    finish(200);
    return;
  }
  if (path === '/api/v1/pairing/verify') {
    if (method !== 'POST') {
      sendError(res, 405, 'method_not_allowed', 'Use POST for /api/v1/pairing/verify', false);
      finish(405);
      return;
    }
    const body = await readJsonBody(req, 8192);
    if (!body.ok) {
      sendError(res, 400, 'bad_request', body.kind === 'too_large' ? 'Request body is too large' : 'Request body must be a JSON object', false);
      finish(400);
      return;
    }
    const meta: VerifyMeta = {
      bridgeName: runtime.bridgeName,
      protocolVersion: config.protocolVersion,
      certFingerprint: runtime.certFingerprint
    };
    const outcome = runtime.pairing.verify(body.value.code, body.value.deviceName, meta);
    if (!outcome.ok) {
      runtime.logger(JSON.stringify({ time: new Date().toISOString(), level: 'info', event: 'pairing_failed', reason: pairingFailureReason(outcome.error.code) }));
      sendError(res, outcome.error.status, outcome.error.code, outcome.error.message, outcome.error.retryable, outcome.error.details);
      finish(outcome.error.status);
      return;
    }
    runtime.logger(JSON.stringify({ time: new Date().toISOString(), level: 'info', event: 'pairing_verified', deviceId: outcome.data.deviceId }));
    sendJson(res, 200, { data: outcome.data });
    finish(200);
    return;
  }
  if (path.startsWith('/api/v1/')) {
    const authHeader = req.headers.authorization;
    let token: string | undefined = undefined;
    if (typeof authHeader === 'string' && authHeader.length > 0) {
      if (authHeader.toLowerCase().startsWith('bearer ')) {
        token = authHeader.substring(7).trim();
      } else {
        token = '__non_bearer__';
      }
    }
    const auth = runtime.pairing.authenticate(token);
    if (!auth.ok) {
      runtime.logger(JSON.stringify({ time: new Date().toISOString(), level: 'info', event: 'auth_failed', reason: authFailureReason(auth.code) }));
      sendError(res, 401, auth.code, auth.message, false);
      finish(401);
      return;
    }
    await handleAuthedRoute(req, res, method, path, runtime, finish);
    return;
  }
  sendError(res, 404, 'not_found', 'Route not found', false);
  finish(404);
}

function createHandler(config: BridgeConfig, runtime: ServerRuntime, startedAt: number): http.RequestListener {
  return (req: http.IncomingMessage, res: http.ServerResponse): void => {
    const requestStarted = Date.now();
    const method = req.method ?? 'GET';
    let path = '/';
    try {
      path = new URL(req.url ?? '/', 'http://127.0.0.1').pathname;
    } catch (error) {
      sendError(res, 400, 'bad_request', 'Malformed request URL', false);
      logAccess(runtime, method, path, 400, requestStarted);
      return;
    }
    const finish: FinishFn = (status: number): void => {
      logAccess(runtime, method, path, status, requestStarted);
    };
    handleRoute(req, res, method, path, config, runtime, startedAt, finish).catch(() => {
      try {
        sendError(res, 500, 'internal_error', 'Internal server error', true);
      } catch (sendFailure) {
        // response may already be sent
      }
      finish(500);
    });
  };
}

export function createBridgeServer(config: BridgeConfig, runtime?: ServerRuntime): http.Server {
  const rt = runtime ?? createDefaultRuntime(config);
  return http.createServer(createHandler(config, rt, Date.now()));
}

export function createBridgeHttpsServer(config: BridgeConfig, tls: TlsMaterial, runtime: ServerRuntime): https.Server {
  return https.createServer({ key: tls.keyPem, cert: tls.certPem }, createHandler(config, runtime, Date.now()));
}
