import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { createBridgeServer, isLoopbackAddress } from '../src/server.ts';
import type { ServerRuntime } from '../src/server.ts';
import { PairingService } from '../src/pairing.ts';
import type { VerifyMeta } from '../src/pairing.ts';
import { FileService } from '../src/fs.ts';
import { TransferService } from '../src/transfers.ts';
import { renderQrAscii } from '../src/qr.ts';

const FP = 'ab'.repeat(32);
const META: VerifyMeta = { bridgeName: 'TestBridge', protocolVersion: '0.1', certFingerprint: FP };

function wrongCodeFor(code: string): string {
  return code === '000000' ? '000001' : '000000';
}

function makeRuntime(pairing: PairingService, logs: string[], ui: string[], certPem: string | null = null): ServerRuntime {
  const fileService = new FileService([]);
  return {
    pairing: pairing,
    certPem: certPem,
    certFingerprint: certPem === null ? '' : FP,
    bridgeName: 'TestBridge',
    roots: [],
    fileService: fileService,
    transferService: new TransferService(fileService),
    logger: (line: string) => {
      logs.push(line);
    },
    ui: (text: string) => {
      ui.push(text);
    }
  };
}

async function withServer(runtime: ServerRuntime, run: (baseUrl: string) => Promise<void>): Promise<void> {
  const server = createBridgeServer({ host: '127.0.0.1', port: 0, version: '0.1.0', protocolVersion: '0.1' }, runtime);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  try {
    const address = server.address() as AddressInfo;
    await run('http://127.0.0.1:' + address.port);
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => (error ? reject(error) : resolve())));
  }
}

function jsonPost(body: Object): RequestInit {
  return { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) };
}

test('startPairing returns 6-digit code, expiry and ochb QR payload', () => {
  const clock = 1000000;
  const service = new PairingService({ now: () => clock });
  const started = service.startPairing({ host: '192.168.2.26', port: 4098, certFingerprint: FP.toUpperCase() });
  assert.match(started.code, /^[0-9]{6}$/);
  assert.equal(started.ttlSeconds, 300);
  assert.equal(started.expiresAt, new Date(clock + 300000).toISOString());
  assert.equal(started.certFingerprint, FP);
  assert.ok(started.qrPayload.startsWith('ochb://pair?v=1&host=192.168.2.26&port=4098&code=' + started.code + '&fp=' + FP));
});

test('QR renderer produces a square module block', () => {
  const lines = renderQrAscii('ochb://pair?v=1&host=127.0.0.1&port=4098&code=123456&fp=' + FP);
  assert.ok(lines.length >= 25);
  assert.equal(lines[0].trim(), '');
  const widths = new Set(lines.map((line) => line.length));
  assert.equal(widths.size, 1);
});

test('verify enforces attempt limit and invalidates the pairing', () => {
  const clock = 5000000;
  const service = new PairingService({ now: () => clock });
  const started = service.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
  const bad = wrongCodeFor(started.code);
  for (let attempt = 1; attempt <= 4; attempt++) {
    const outcome = service.verify(bad, 'device', META);
    assert.equal(outcome.ok, false);
    if (!outcome.ok) {
      assert.equal(outcome.error.status, 400);
      assert.equal(outcome.error.code, 'pairing_code_invalid');
      const details = outcome.error.details as Record<string, number>;
      assert.equal(details.attemptsRemaining, 5 - attempt);
    }
  }
  const fifth = service.verify(bad, 'device', META);
  assert.equal(fifth.ok, false);
  if (!fifth.ok) {
    assert.equal(fifth.error.status, 429);
    assert.equal(fifth.error.code, 'pairing_too_many_attempts');
  }
  const after = service.verify(started.code, 'device', META);
  assert.equal(after.ok, false);
  if (!after.ok) {
    assert.equal(after.error.code, 'pairing_not_active');
  }
});

test('verify rejects an expired pairing code', () => {
  let clock = 7000000;
  const service = new PairingService({ now: () => clock, ttlMs: 300000 });
  const started = service.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
  clock += 300001;
  const outcome = service.verify(started.code, 'device', META);
  assert.equal(outcome.ok, false);
  if (!outcome.ok) {
    assert.equal(outcome.error.code, 'pairing_code_expired');
  }
});

test('verify issues a token once and marks the code as used', () => {
  const service = new PairingService();
  const started = service.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
  const ok = service.verify(started.code, 'nova 14 Ultra', META);
  assert.equal(ok.ok, true);
  if (ok.ok) {
    assert.match(ok.data.deviceId, /^dev_[0-9a-f]{16}$/);
    assert.match(ok.data.token, /^[A-Za-z0-9_-]{43}$/);
    assert.equal(ok.data.bridgeName, 'TestBridge');
    assert.equal(ok.data.certFingerprint, FP);
    assert.equal(service.authenticate(ok.data.token).ok, true);
    const invalid = service.authenticate('x'.repeat(43));
    assert.equal(invalid.ok, false);
    if (!invalid.ok) {
      assert.equal(invalid.code, 'invalid_token');
    }
    const missing = service.authenticate(undefined);
    assert.equal(missing.ok, false);
    if (!missing.ok) {
      assert.equal(missing.code, 'missing_token');
    }
    const replay = service.verify(started.code, 'other device', META);
    assert.equal(replay.ok, false);
    if (!replay.ok) {
      assert.equal(replay.error.code, 'pairing_code_used');
    }
  }
});

test('verify enforces the paired device limit', () => {
  const service = new PairingService({ maxDevices: 1 });
  const first = service.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
  assert.equal(service.verify(first.code, 'first', META).ok, true);
  const second = service.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
  const limit = service.verify(second.code, 'second', META);
  assert.equal(limit.ok, false);
  if (!limit.ok) {
    assert.equal(limit.error.status, 409);
    assert.equal(limit.error.code, 'device_limit_reached');
  }
});

test('PairingService persists only token hashes across instances', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'och-bridge-'));
  try {
    const statePath = path.join(dir, 'state.json');
    const svc1 = new PairingService({ statePath: statePath });
    const started = svc1.startPairing({ host: '127.0.0.1', port: 4098, certFingerprint: FP });
    const ok = svc1.verify(started.code, 'persisted', META);
    assert.equal(ok.ok, true);
    if (ok.ok) {
      const raw = fs.readFileSync(statePath, 'utf8');
      assert.equal(raw.includes(ok.data.token), false);
      const hash = createHash('sha256').update(ok.data.token, 'utf8').digest('hex');
      assert.equal(raw.includes(hash), true);
      const svc2 = new PairingService({ statePath: statePath });
      const auth = svc2.authenticate(ok.data.token);
      assert.equal(auth.ok, true);
      if (auth.ok) {
        assert.equal(auth.device.name, 'persisted');
      }
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('HTTP pairing flow, auth gate, capabilities and log redaction', async () => {
  const logs: string[] = [];
  const ui: string[] = [];
  const runtime = makeRuntime(new PairingService(), logs, ui);
  let pairingCode = '';
  let token = '';
  await withServer(runtime, async (baseUrl: string) => {
    const infoRes = await fetch(baseUrl + '/api/v1/info');
    assert.equal(infoRes.status, 200);
    const info = await infoRes.json() as Record<string, unknown>;
    assert.deepEqual(info.capabilities, ['health', 'pairing', 'fs', 'transfers']);

    const startRes = await fetch(baseUrl + '/api/v1/pairing/start', jsonPost({ advertiseHost: '192.168.2.26', port: 4098 }));
    assert.equal(startRes.status, 200);
    const startBody = await startRes.json() as { data: { code: string; qrPayload: string; host: string; port: number } };
    pairingCode = startBody.data.code;
    assert.match(pairingCode, /^[0-9]{6}$/);
    assert.equal(startBody.data.host, '192.168.2.26');
    assert.equal(startBody.data.port, 4098);
    const uiText = ui.join('\n');
    assert.ok(uiText.includes('Pairing code: ' + pairingCode));
    assert.ok(uiText.includes('192.168.2.26:4098'));
    assert.ok(uiText.split('\n').length >= 30);

    const badRes = await fetch(baseUrl + '/api/v1/pairing/verify', jsonPost({ code: wrongCodeFor(pairingCode), deviceName: 'test' }));
    assert.equal(badRes.status, 400);
    const badBody = await badRes.json() as { error: { code: string; retryable: boolean } };
    assert.equal(badBody.error.code, 'pairing_code_invalid');
    assert.equal(badBody.error.retryable, false);

    const verifyRes = await fetch(baseUrl + '/api/v1/pairing/verify', jsonPost({ code: pairingCode, deviceName: 'nova 14 Ultra' }));
    assert.equal(verifyRes.status, 200);
    const verifyBody = await verifyRes.json() as { data: { token: string; deviceId: string; protocolVersion: string } };
    token = verifyBody.data.token;
    assert.match(token, /^[A-Za-z0-9_-]{43}$/);
    assert.equal(verifyBody.data.protocolVersion, '0.1');

    const replayRes = await fetch(baseUrl + '/api/v1/pairing/verify', jsonPost({ code: pairingCode, deviceName: 'nova 14 Ultra' }));
    assert.equal(replayRes.status, 400);
    const replayBody = await replayRes.json() as { error: { code: string } };
    assert.equal(replayBody.error.code, 'pairing_code_used');

    const noAuth = await fetch(baseUrl + '/api/v1/fs/roots');
    assert.equal(noAuth.status, 401);
    const noAuthBody = await noAuth.json() as { error: { code: string } };
    assert.equal(noAuthBody.error.code, 'missing_token');

    const badAuth = await fetch(baseUrl + '/api/v1/fs/roots', { headers: { Authorization: 'Bearer not-a-token' } });
    assert.equal(badAuth.status, 401);
    const badAuthBody = await badAuth.json() as { error: { code: string } };
    assert.equal(badAuthBody.error.code, 'invalid_token');

    const authed = await fetch(baseUrl + '/api/v1/fs/roots', { headers: { Authorization: 'Bearer ' + token } });
    assert.equal(authed.status, 200);
    const authedBody = await authed.json() as { data: unknown[] };
    assert.deepEqual(authedBody.data, []);

    const certRes = await fetch(baseUrl + '/api/v1/pairing/cert');
    assert.equal(certRes.status, 503);
  });
  const logsText = logs.join('\n');
  assert.equal(logsText.includes(token), false);
  assert.equal(logsText.includes(pairingCode), false);
  assert.equal(logsText.toLowerCase().includes('authorization'), false);
  for (const line of logs) {
    const parsed = JSON.parse(line) as Record<string, unknown>;
    const event = String(parsed.event);
    assert.equal('token' in parsed, false);
    assert.equal('authorization' in parsed, false);
    if (event === 'request' || event === 'pairing_started' || event === 'pairing_verified') {
      assert.equal('code' in parsed, false);
    }
  }
});

test('GET /api/v1/pairing/cert returns PEM and fingerprint when TLS is configured', async () => {
  const logs: string[] = [];
  const ui: string[] = [];
  const pem = '-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----';
  const runtime = makeRuntime(new PairingService(), logs, ui, pem);
  await withServer(runtime, async (baseUrl: string) => {
    const res = await fetch(baseUrl + '/api/v1/pairing/cert');
    assert.equal(res.status, 200);
    const body = await res.json() as { data: { certPem: string; fingerprint: string } };
    assert.equal(body.data.certPem, pem);
    assert.equal(body.data.fingerprint, FP);
  });
});

test('isLoopbackAddress recognizes loopback forms', () => {
  assert.equal(isLoopbackAddress('127.0.0.1'), true);
  assert.equal(isLoopbackAddress('::1'), true);
  assert.equal(isLoopbackAddress('::ffff:127.0.0.1'), true);
  assert.equal(isLoopbackAddress('192.168.2.26'), false);
  assert.equal(isLoopbackAddress(undefined), false);
});
