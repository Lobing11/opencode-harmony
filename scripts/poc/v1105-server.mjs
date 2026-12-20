// V1.1-05 PoC test server (Node.js, no external dependencies).
// HTTP  :4210  GET /hello, GET /download?bytes=&chunk=&interval=, PUT /upload?id=&offset=&total=,
//              GET /upload/result?id=, GET /cert.pem, WebSocket upgrade /ws (text echo)
// HTTPS :4443  GET /hello, GET /cert.pem (self-signed cert loaded from POC_CERT_DIR)
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const HTTP_PORT = Number(process.env.POC_HTTP_PORT || 4210);
const HTTPS_PORT = Number(process.env.POC_HTTPS_PORT || 4443);
const CERT_DIR = process.env.POC_CERT_DIR || '.poc-cert';
const certPath = path.join(CERT_DIR, 'cert.pem');
const keyPath = path.join(CERT_DIR, 'key.pem');

function log(...args) {
  console.log(new Date().toISOString(), ...args);
}

function patternChunk(size) {
  const buf = Buffer.allocUnsafe(size);
  for (let i = 0; i < size; i++) {
    buf[i] = (i * 31 + 7) & 0xff;
  }
  return buf;
}

const uploads = new Map();

function handleCommon(req, res, isTls) {
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/hello') {
    const body = JSON.stringify({ ok: true, tls: isTls, msg: 'hello from v1105 poc server' });
    res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
    res.end(body);
    log('HELLO', isTls ? 'https' : 'http', req.socket.remoteAddress);
    return true;
  }
  if (url.pathname === '/cert.pem') {
    try {
      const pem = fs.readFileSync(certPath);
      res.writeHead(200, { 'Content-Type': 'application/x-pem-file', 'Content-Length': pem.length });
      res.end(pem);
      log('CERT_SERVED', pem.length);
    } catch (e) {
      res.writeHead(500);
      res.end('cert missing');
    }
    return true;
  }
  return false;
}

function handleDownload(req, res, url) {
  const total = Math.max(1, Math.min(Number(url.searchParams.get('bytes') || 52428800), 268435456));
  const chunkSize = Math.max(1024, Math.min(Number(url.searchParams.get('chunk') || 65536), 1048576));
  const interval = Math.max(0, Math.min(Number(url.searchParams.get('interval') || 5), 1000));
  const chunkData = patternChunk(chunkSize);
  res.writeHead(200, {
    'Content-Type': 'application/octet-stream',
    'Content-Length': total,
    'Cache-Control': 'no-store'
  });
  let sent = 0;
  let stopped = false;
  res.on('close', () => {
    if (sent < total) {
      stopped = true;
      log('DOWNLOAD_ABORT', total, sent);
    }
  });
  const pump = () => {
    if (stopped) {
      return;
    }
    if (sent >= total) {
      res.end();
      log('DOWNLOAD_DONE', total);
      return;
    }
    const want = Math.min(chunkSize, total - sent);
    const part = want === chunkSize ? chunkData : patternChunk(want);
    const ok = res.write(part);
    sent += want;
    if (!ok) {
      res.once('drain', () => setTimeout(pump, interval));
    } else {
      setTimeout(pump, interval);
    }
  };
  log('DOWNLOAD_START', total, chunkSize, interval);
  pump();
}

function handleUpload(req, res, url) {
  if (req.method === 'GET' && url.pathname === '/upload/result') {
    const id = url.searchParams.get('id') || '';
    const state = uploads.get(id);
    if (!state) {
      res.writeHead(404, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: 'unknown id' }));
      return;
    }
    const body = JSON.stringify({ received: state.received, total: state.total, sha256: state.sha256 });
    res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }
  if (req.method === 'PUT' && url.pathname === '/upload') {
    const id = url.searchParams.get('id') || '';
    const offset = Number(url.searchParams.get('offset') || 0);
    const total = Number(url.searchParams.get('total') || 0);
    let state = uploads.get(id);
    if (!state) {
      state = { received: 0, total: total, hash: crypto.createHash('sha256'), sha256: null };
      uploads.set(id, state);
    }
    if (state.total === 0) {
      state.total = total;
    }
    if (offset !== state.received) {
      res.writeHead(409, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: 'offset mismatch', expected: state.received, got: offset }));
      return;
    }
    const parts = [];
    req.on('data', (chunk) => parts.push(chunk));
    req.on('end', () => {
      const buf = Buffer.concat(parts);
      state.hash.update(buf);
      state.received += buf.length;
      if (state.sha256 === null && state.received >= state.total) {
        state.sha256 = state.hash.digest('hex');
      }
      const resp = JSON.stringify({ received: state.received, total: state.total });
      res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(resp) });
      res.end(resp);
      log('UPLOAD_CHUNK', id, offset, buf.length, state.received, state.sha256 === null ? 'partial' : 'complete');
    });
    return;
  }
  res.writeHead(404);
  res.end('not found');
}

function wsTextFrame(text) {
  const payload = Buffer.from(text, 'utf8');
  let header;
  if (payload.length < 126) {
    header = Buffer.from([0x81, payload.length]);
  } else if (payload.length < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x81;
    header[1] = 126;
    header.writeUInt16BE(payload.length, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x81;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(payload.length), 2);
  }
  return Buffer.concat([header, payload]);
}

function wsPongFrame() {
  return Buffer.from([0x8a, 0x00]);
}

function processWsFrames(buffer) {
  let rest = buffer;
  const replies = [];
  let closed = false;
  while (rest.length >= 2) {
    const b0 = rest[0];
    const b1 = rest[1];
    const opcode = b0 & 0x0f;
    const masked = (b1 & 0x80) !== 0;
    let len = b1 & 0x7f;
    let pos = 2;
    if (len === 126) {
      if (rest.length < pos + 2) {
        break;
      }
      len = rest.readUInt16BE(pos);
      pos += 2;
    } else if (len === 127) {
      if (rest.length < pos + 8) {
        break;
      }
      len = Number(rest.readBigUInt64BE(pos));
      pos += 8;
    }
    let maskKey = null;
    if (masked) {
      if (rest.length < pos + 4) {
        break;
      }
      maskKey = rest.subarray(pos, pos + 4);
      pos += 4;
    }
    if (rest.length < pos + len) {
      break;
    }
    const raw = Buffer.from(rest.subarray(pos, pos + len));
    if (maskKey) {
      for (let i = 0; i < raw.length; i++) {
        raw[i] = raw[i] ^ maskKey[i % 4];
      }
    }
    rest = rest.subarray(pos + len);
    if (opcode === 1) {
      const text = raw.toString('utf8');
      log('WS_TEXT', text);
      replies.push('echo:' + text);
    } else if (opcode === 8) {
      closed = true;
      break;
    } else if (opcode === 9) {
      replies.push(null);
    }
  }
  return { rest: rest, replies: replies, closed: closed };
}

function attachWs(socket) {
  let buffer = Buffer.alloc(0);
  socket.on('data', (data) => {
    buffer = Buffer.concat([buffer, data]);
    const out = processWsFrames(buffer);
    buffer = out.rest;
    for (const reply of out.replies) {
      socket.write(reply === null ? wsPongFrame() : wsTextFrame(reply));
    }
    if (out.closed) {
      socket.end();
    }
  });
  socket.on('close', () => {
    log('WS_CLOSE');
  });
  socket.on('error', () => {
    log('WS_ERROR');
  });
}

function handleUpgrade(req, socket) {
  if (!req.url || !req.url.startsWith('/ws')) {
    socket.destroy();
    return;
  }
  const key = req.headers['sec-websocket-key'];
  const accept = crypto.createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\n' +
    'Upgrade: websocket\r\n' +
    'Connection: Upgrade\r\n' +
    'Sec-WebSocket-Accept: ' + accept + '\r\n\r\n');
  log('WS_CONNECT');
  attachWs(socket);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (handleCommon(req, res, false)) {
    return;
  }
  if (req.method === 'GET' && url.pathname === '/download') {
    handleDownload(req, res, url);
    return;
  }
  if (url.pathname === '/upload' || url.pathname === '/upload/result') {
    handleUpload(req, res, url);
    return;
  }
  res.writeHead(404);
  res.end('not found');
});
server.on('upgrade', handleUpgrade);
server.listen(HTTP_PORT, '0.0.0.0', () => log('LISTEN_HTTP', HTTP_PORT));

if (fs.existsSync(certPath) && fs.existsSync(keyPath)) {
  const httpsServer = https.createServer({
    key: fs.readFileSync(keyPath),
    cert: fs.readFileSync(certPath)
  }, (req, res) => {
    const url = new URL(req.url, 'https://localhost');
    if (handleCommon(req, res, true)) {
      return;
    }
    res.writeHead(404);
    res.end('not found');
  });
  httpsServer.listen(HTTPS_PORT, '0.0.0.0', () => log('LISTEN_HTTPS', HTTPS_PORT));
} else {
  log('HTTPS_SKIPPED_NO_CERT', CERT_DIR);
}
