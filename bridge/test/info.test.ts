import test from 'node:test';
import assert from 'node:assert/strict';
import type { AddressInfo } from 'node:net';
import { createBridgeServer } from '../src/server.ts';
import { DEFAULT_HOST, DEFAULT_PORT, parseConfig } from '../src/config.ts';

async function withServer(run: (baseUrl: string) => Promise<void>): Promise<void> {
  const server = createBridgeServer({ host: '127.0.0.1', port: 0, version: '0.1.0', protocolVersion: '0.1' });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  try {
    const address = server.address() as AddressInfo;
    await run('http://127.0.0.1:' + address.port);
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => (error ? reject(error) : resolve())));
  }
}

test('GET /api/v1/info returns service identity and protocol version', async () => {
  await withServer(async (baseUrl: string) => {
    const response = await fetch(baseUrl + '/api/v1/info');
    assert.equal(response.status, 200);
    const body = await response.json() as Record<string, unknown>;
    assert.equal(body.service, 'opencode-harmony-bridge');
    assert.equal(body.version, '0.1.0');
    assert.equal(body.protocolVersion, '0.1');
    assert.equal(body.status, 'ok');
    assert.deepEqual(body.capabilities, ['health', 'pairing', 'fs', 'transfers']);
  });
});

test('GET /health returns ok', async () => {
  await withServer(async (baseUrl: string) => {
    const response = await fetch(baseUrl + '/health');
    assert.equal(response.status, 200);
    const body = await response.json() as Record<string, unknown>;
    assert.equal(body.status, 'ok');
  });
});

test('unknown route returns 404 json error', async () => {
  await withServer(async (baseUrl: string) => {
    const response = await fetch(baseUrl + '/nope');
    assert.equal(response.status, 404);
    const body = await response.json() as Record<string, Record<string, unknown>>;
    assert.equal(body.error.code, 'not_found');
  });
});

test('POST /api/v1/info returns 405', async () => {
  await withServer(async (baseUrl: string) => {
    const response = await fetch(baseUrl + '/api/v1/info', { method: 'POST' });
    assert.equal(response.status, 405);
    const body = await response.json() as Record<string, Record<string, unknown>>;
    assert.equal(body.error.code, 'method_not_allowed');
  });
});

test('parseConfig uses defaults and applies env/args overrides', () => {
  const defaults = parseConfig([], {});
  assert.equal(defaults.host, DEFAULT_HOST);
  assert.equal(defaults.port, DEFAULT_PORT);
  const fromEnv = parseConfig([], { BRIDGE_HOST: '127.0.0.1', BRIDGE_PORT: '4210' });
  assert.equal(fromEnv.host, '127.0.0.1');
  assert.equal(fromEnv.port, 4210);
  const fromArgs = parseConfig(['--host', '127.0.0.1', '--port', '4200'], { BRIDGE_PORT: '4210' });
  assert.equal(fromArgs.host, '127.0.0.1');
  assert.equal(fromArgs.port, 4200);
  assert.throws(() => parseConfig(['--port', '0'], {}));
  assert.throws(() => parseConfig(['--unknown'], {}));
});
