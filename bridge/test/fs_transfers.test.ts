import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { createBridgeServer } from '../src/server.ts';
import type { ServerRuntime } from '../src/server.ts';
import { PairingService } from '../src/pairing.ts';
import { FileService } from '../src/fs.ts';
import type { RootConfig } from '../src/fs.ts';
import { TransferService } from '../src/transfers.ts';

interface Ctx {
  baseUrl: string;
  token: string;
  rootDir: string;
  outsideDir: string;
  linkCreated: boolean;
  logs: string[];
}

interface ApiResult {
  status: number;
  json: Record<string, unknown> | null;
  bytes: Buffer;
  headers: Headers;
}

function sha256Hex(data: Buffer): string {
  return createHash('sha256').update(data).digest('hex');
}

async function api(baseUrl: string, token: string, method: string, pathname: string, body?: unknown): Promise<ApiResult> {
  const headers: Record<string, string> = {};
  if (token.length > 0) {
    headers['Authorization'] = 'Bearer ' + token;
  }
  let payload: BodyInit | undefined = undefined;
  if (body instanceof Uint8Array) {
    headers['Content-Type'] = 'application/octet-stream';
    payload = body;
  } else if (body !== undefined) {
    headers['Content-Type'] = 'application/json';
    payload = JSON.stringify(body);
  }
  const response = await fetch(baseUrl + pathname, { method: method, headers: headers, body: payload });
  const arrayBuffer = await response.arrayBuffer();
  const bytes = Buffer.from(arrayBuffer);
  let json: Record<string, unknown> | null = null;
  try {
    json = JSON.parse(bytes.toString('utf8')) as Record<string, unknown>;
  } catch (error) {
    json = null;
  }
  return { status: response.status, json: json, bytes: bytes, headers: response.headers };
}

async function withBridge(run: (ctx: Ctx) => Promise<void>): Promise<void> {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'och-bridge-fs-'));
  const rootDir = path.join(tmp, 'dl');
  const outsideDir = path.join(tmp, 'outside');
  fs.mkdirSync(path.join(rootDir, 'Projects'), { recursive: true });
  fs.mkdirSync(outsideDir, { recursive: true });
  const notes = Buffer.from('hello download world '.repeat(80), 'utf8');
  fs.writeFileSync(path.join(rootDir, 'Projects', 'notes.txt'), notes);
  fs.writeFileSync(path.join(rootDir, 'README.md'), '# readme');
  fs.writeFileSync(path.join(rootDir, 'alpha.txt'), 'a');
  fs.writeFileSync(path.join(rootDir, 'Zeta.txt'), 'z');
  fs.writeFileSync(path.join(rootDir, '.hidden.tr_1.part'), 'part');
  fs.writeFileSync(path.join(outsideDir, 'secret.txt'), 'secret');
  let linkCreated = false;
  try {
    fs.symlinkSync(outsideDir, path.join(rootDir, 'link-out'), 'junction');
    linkCreated = true;
  } catch (error) {
    linkCreated = false;
  }
  const roots: RootConfig[] = [
    { id: 'downloads', name: 'Downloads', path: rootDir, readOnly: false },
    { id: 'ro', name: 'ReadOnly', path: rootDir, readOnly: true }
  ];
  const fileService = new FileService(roots);
  const transferService = new TransferService(fileService);
  const pairing = new PairingService();
  const logs: string[] = [];
  const runtime: ServerRuntime = {
    pairing: pairing,
    certPem: null,
    certFingerprint: '',
    bridgeName: 'TestBridge',
    roots: roots,
    fileService: fileService,
    transferService: transferService,
    logger: (line: string) => {
      logs.push(line);
    },
    ui: (text: string) => {
      logs.push(text);
    }
  };
  const server = createBridgeServer({ host: '127.0.0.1', port: 0, version: '0.1.0', protocolVersion: '0.1' }, runtime);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  const baseUrl = 'http://127.0.0.1:' + (server.address() as AddressInfo).port;
  try {
    const startRes = await fetch(baseUrl + '/api/v1/pairing/start', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ advertiseHost: '127.0.0.1', port: 4098 })
    });
    const startJson = await startRes.json() as { data: { code: string } };
    const verifyRes = await fetch(baseUrl + '/api/v1/pairing/verify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ code: startJson.data.code, deviceName: 'contract-test' })
    });
    const verifyJson = await verifyRes.json() as { data: { token: string } };
    await run({ baseUrl: baseUrl, token: verifyJson.data.token, rootDir: rootDir, outsideDir: outsideDir,
      linkCreated: linkCreated, logs: logs });
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => (error ? reject(error) : resolve())));
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

test('fs roots, list ordering, pagination and stat', async () => {
  await withBridge(async (ctx: Ctx) => {
    const roots = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/roots');
    assert.equal(roots.status, 200);
    assert.deepEqual(roots.json?.data, [
      { id: 'downloads', name: 'Downloads', readOnly: false },
      { id: 'ro', name: 'ReadOnly', readOnly: true }
    ]);

    const list = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads');
    assert.equal(list.status, 200);
    const entries = list.json?.data as Array<{ name: string; type: string; size: number }>;
    assert.deepEqual(entries.map((entry) => entry.name), ['Projects', 'alpha.txt', 'README.md', 'Zeta.txt']);
    assert.equal(entries[0].type, 'dir');
    assert.equal(entries[0].size, 0);
    assert.equal(list.json?.cursor, null);
    if (ctx.linkCreated) {
      assert.equal(entries.some((entry) => entry.name === 'link-out'), false);
    }
    assert.equal(entries.some((entry) => entry.name === '.hidden.tr_1.part'), false);

    const page1 = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&limit=2');
    assert.equal(page1.status, 200);
    assert.equal((page1.json?.data as unknown[]).length, 2);
    assert.match(String(page1.json?.cursor), /^[A-Za-z0-9_-]+$/);
    const page2 = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&limit=2&cursor=' + String(page1.json?.cursor));
    assert.equal(page2.status, 200);
    assert.equal((page2.json?.data as unknown[]).length, 2);
    assert.equal(page2.json?.cursor, null);

    const sub = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&path=Projects');
    assert.equal(sub.status, 200);
    assert.deepEqual((sub.json?.data as Array<{ name: string }>).map((entry) => entry.name), ['notes.txt']);

    const stat = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/stat?root=downloads&path=Projects/notes.txt');
    assert.equal(stat.status, 200);
    const statData = stat.json?.data as { name: string; type: string; size: number };
    assert.equal(statData.name, 'notes.txt');
    assert.equal(statData.type, 'file');
    assert.equal(statData.size, 1680);

    const missing = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/stat?root=downloads&path=Projects/nope.txt');
    assert.equal(missing.status, 404);
    assert.equal((missing.json?.error as { code: string }).code, 'file_not_found');

    const notDir = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&path=Projects/notes.txt');
    assert.equal(notDir.status, 400);
    assert.equal((notDir.json?.error as { code: string }).code, 'not_a_directory');

    const badCursor = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&cursor=bad');
    assert.equal(badCursor.status, 400);
    assert.equal((badCursor.json?.error as { code: string }).code, 'invalid_argument');
  });
});

test('path sandbox rejects traversal, absolute paths, drive paths and symlink escape', async () => {
  await withBridge(async (ctx: Ctx) => {
    const badPaths = ['..', '../outside', 'Projects/../..', 'Projects/../notes.txt', '/etc/passwd', 'Projects\\notes.txt', 'C:/Windows/win.ini', 'a//b', 'Projects/'];
    for (const bad of badPaths) {
      const res = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&path=' + encodeURIComponent(bad));
      assert.equal(res.status, 400, 'expected 400 path_invalid for ' + bad);
      assert.equal((res.json?.error as { code: string }).code, 'path_invalid', 'bad path: ' + bad);
    }
    const badStat = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/stat?root=downloads&path=' + encodeURIComponent('..\\outside\\secret.txt'));
    assert.equal(badStat.status, 400);
    assert.equal((badStat.json?.error as { code: string }).code, 'path_invalid');

    const badRoot = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=nope&path=');
    assert.equal(badRoot.status, 403);
    assert.equal((badRoot.json?.error as { code: string }).code, 'root_not_allowed');

    if (ctx.linkCreated) {
      const escape = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/list?root=downloads&path=link-out');
      assert.equal(escape.status, 403);
      assert.equal((escape.json?.error as { code: string }).code, 'path_outside_root');
      const escapeStat = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/fs/stat?root=downloads&path=link-out/secret.txt');
      assert.equal(escapeStat.status, 403);
      assert.equal((escapeStat.json?.error as { code: string }).code, 'path_outside_root');
    }
  });
});

test('upload: chunks, offset mismatch, checksum, atomic overwrite and conflict policies', async () => {
  await withBridge(async (ctx: Ctx) => {
    const content = Buffer.alloc(700000);
    for (let i = 0; i < content.length; i++) {
      content[i] = (i * 17 + 3) & 0xff;
    }
    const contentSha = sha256Hex(content);
    const created = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'upload.bin', size: content.length, sha256: contentSha, chunkSize: 524288
    });
    assert.equal(created.status, 200);
    const createdData = created.json?.data as Record<string, unknown>;
    const transferId = String(createdData.transferId);
    assert.match(transferId, /^tr_[0-9a-f]{16}$/);
    assert.equal(createdData.status, 'transferring');
    assert.equal(createdData.chunkSize, 524288);
    assert.equal(createdData.maxChunkSize, 4194304);
    assert.equal(createdData.remotePath, 'Projects/upload.bin');
    assert.equal(createdData.totalBytes, content.length);

    const chunk1 = content.subarray(0, 524288);
    const put1 = await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + transferId + '/chunk?offset=0', chunk1);
    assert.equal(put1.status, 200);
    assert.equal((put1.json?.data as Record<string, unknown>).receivedBytes, 524288);
    assert.equal((put1.json?.data as Record<string, unknown>).nextOffset, 524288);

    const wrongOffset = await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + transferId + '/chunk?offset=0', chunk1);
    assert.equal(wrongOffset.status, 409);
    const wrongOffsetError = wrongOffset.json?.error as { code: string; details: { expectedOffset: number } };
    assert.equal(wrongOffsetError.code, 'offset_mismatch');
    assert.equal(wrongOffsetError.details.expectedOffset, 524288);

    const mid = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/transfers/' + transferId);
    assert.equal(mid.status, 200);
    const midData = mid.json?.data as Record<string, unknown>;
    assert.equal(midData.status, 'transferring');
    assert.equal(midData.receivedBytes, 524288);
    assert.equal(midData.size, content.length);

    const chunk2 = content.subarray(524288);
    const put2 = await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + transferId + '/chunk?offset=524288', chunk2);
    assert.equal(put2.status, 200);
    assert.equal((put2.json?.data as Record<string, unknown>).nextOffset, content.length);

    const completed = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + transferId + '/complete', { sha256: contentSha });
    assert.equal(completed.status, 200);
    const completedData = completed.json?.data as Record<string, unknown>;
    assert.equal(completedData.status, 'completed');
    assert.equal(completedData.verified, true);
    assert.equal(completedData.remotePath, 'Projects/upload.bin');
    assert.equal(completedData.sha256, contentSha);
    const uploaded = fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'upload.bin'));
    assert.equal(uploaded.length, content.length);
    assert.equal(sha256Hex(uploaded), contentSha);
    const remainingParts = fs.readdirSync(path.join(ctx.rootDir, 'Projects')).filter((name) => name.endsWith('.part'));
    assert.deepEqual(remainingParts, []);

    const idempotent = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + transferId + '/complete', { sha256: contentSha });
    assert.equal(idempotent.status, 200);
    assert.equal((idempotent.json?.data as Record<string, unknown>).status, 'completed');

    const badContent = Buffer.from('wrong data', 'utf8');
    const badCreated = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'bad.bin', size: 5,
      sha256: sha256Hex(Buffer.from('12345', 'utf8'))
    });
    const badId = String((badCreated.json?.data as Record<string, unknown>).transferId);
    await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + badId + '/chunk?offset=0', Buffer.from('abcde', 'utf8'));
    const mismatch = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + badId + '/complete', { sha256: sha256Hex(Buffer.from('12345', 'utf8')) });
    assert.equal(mismatch.status, 422);
    assert.equal((mismatch.json?.error as { code: string }).code, 'checksum_mismatch');
    const cancelBad = await api(ctx.baseUrl, ctx.token, 'DELETE', '/api/v1/transfers/' + badId);
    assert.equal(cancelBad.status, 200);

    // conflict: no policy -> 409 conflict
    fs.writeFileSync(path.join(ctx.rootDir, 'Projects', 'conflict.txt'), 'OLD');
    const conflict = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'conflict.txt', size: 3,
      sha256: sha256Hex(Buffer.from('NEW', 'utf8'))
    });
    assert.equal(conflict.status, 409);
    const conflictError = conflict.json?.error as { code: string; details: { existing: { name: string; size: number } } };
    assert.equal(conflictError.code, 'conflict');
    assert.equal(conflictError.details.existing.name, 'conflict.txt');
    assert.equal(conflictError.details.existing.size, 3);

    // overwrite: old file stays until complete
    const overwrite = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'conflict.txt', size: 3,
      sha256: sha256Hex(Buffer.from('NEW', 'utf8')), conflictPolicy: 'overwrite'
    });
    assert.equal(overwrite.status, 200);
    const overwriteId = String((overwrite.json?.data as Record<string, unknown>).transferId);
    await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + overwriteId + '/chunk?offset=0', Buffer.from('NEW', 'utf8'));
    assert.equal(fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'conflict.txt'), 'utf8'), 'OLD');
    const overwriteDone = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + overwriteId + '/complete', { sha256: sha256Hex(Buffer.from('NEW', 'utf8')) });
    assert.equal(overwriteDone.status, 200);
    assert.equal(fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'conflict.txt'), 'utf8'), 'NEW');

    // keepBoth: saves as conflict (1).txt and leaves original intact
    const keepBoth = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'conflict.txt', size: 6,
      sha256: sha256Hex(Buffer.from('SECOND', 'utf8')), conflictPolicy: 'keepBoth'
    });
    assert.equal(keepBoth.status, 200);
    const keepData = keepBoth.json?.data as Record<string, unknown>;
    assert.equal(keepData.remotePath, 'Projects/conflict (1).txt');
    const keepId = String(keepData.transferId);
    await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + keepId + '/chunk?offset=0', Buffer.from('SECOND', 'utf8'));
    const keepDone = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + keepId + '/complete', { sha256: sha256Hex(Buffer.from('SECOND', 'utf8')) });
    assert.equal(keepDone.status, 200);
    assert.equal(fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'conflict.txt'), 'utf8'), 'NEW');
    assert.equal(fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'conflict (1).txt'), 'utf8'), 'SECOND');

    // read-only root rejects uploads
    const readOnly = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'ro', dir: 'Projects', name: 'ro.txt', size: 1, sha256: sha256Hex(Buffer.from('x', 'utf8'))
    });
    assert.equal(readOnly.status, 403);
    assert.equal((readOnly.json?.error as { code: string }).code, 'permission_denied');
  });
});

test('download: create, content, Range resume, completion checksum', async () => {
  await withBridge(async (ctx: Ctx) => {
    const original = fs.readFileSync(path.join(ctx.rootDir, 'Projects', 'notes.txt'));
    const originalSha = sha256Hex(original);
    const created = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'download', root: 'downloads', path: 'Projects/notes.txt'
    });
    assert.equal(created.status, 200);
    const data = created.json?.data as Record<string, unknown>;
    const transferId = String(data.transferId);
    assert.equal(data.direction, 'download');
    assert.equal(data.status, 'ready');
    assert.equal(data.size, original.length);
    assert.equal(data.sha256, originalSha);
    assert.equal(data.downloadUrl, '/api/v1/transfers/' + transferId + '/content');

    const full = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/transfers/' + transferId + '/content');
    assert.equal(full.status, 200);
    assert.equal(full.headers.get('x-content-sha256'), originalSha);
    assert.equal(full.headers.get('accept-ranges'), 'bytes');
    assert.equal(Buffer.compare(full.bytes, original), 0);

    const range = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/transfers/' + transferId + '/content', undefined);
    assert.equal(range.status, 200);
    const response = await fetch(ctx.baseUrl + '/api/v1/transfers/' + transferId + '/content', {
      headers: { Authorization: 'Bearer ' + ctx.token, Range: 'bytes=100-' }
    });
    const rangeBytes = Buffer.from(await response.arrayBuffer());
    assert.equal(response.status, 206);
    assert.equal(response.headers.get('content-range'), 'bytes 100-' + (original.length - 1) + '/' + original.length);
    assert.equal(Buffer.compare(rangeBytes, original.subarray(100)), 0);

    const badRange = await fetch(ctx.baseUrl + '/api/v1/transfers/' + transferId + '/content', {
      headers: { Authorization: 'Bearer ' + ctx.token, Range: 'bytes=999999-' }
    });
    assert.equal(badRange.status, 416);
    const badRangeBody = await badRange.json() as { error: { code: string } };
    assert.equal(badRangeBody.error.code, 'range_not_satisfiable');

    const wrongComplete = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + transferId + '/complete', { sha256: '0'.repeat(64) });
    assert.equal(wrongComplete.status, 422);
    assert.equal((wrongComplete.json?.error as { code: string }).code, 'checksum_mismatch');

    const completed = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers/' + transferId + '/complete', { sha256: originalSha });
    assert.equal(completed.status, 200);
    assert.equal((completed.json?.data as Record<string, unknown>).status, 'completed');
    assert.equal((completed.json?.data as Record<string, unknown>).verified, true);

    const after = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/transfers/' + transferId);
    assert.equal((after.json?.data as Record<string, unknown>).status, 'completed');
  });
});

test('cancel, delete, state errors, auth gate and active transfer limit', async () => {
  await withBridge(async (ctx: Ctx) => {
    const payload = Buffer.from('cancel me', 'utf8');
    const created = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'upload', root: 'downloads', dir: 'Projects', name: 'cancel.bin', size: payload.length, sha256: sha256Hex(payload)
    });
    const id = String((created.json?.data as Record<string, unknown>).transferId);
    await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + id + '/chunk?offset=0', payload);
    const partFilesBefore = fs.readdirSync(path.join(ctx.rootDir, 'Projects')).filter((name) => name.endsWith('.part'));
    assert.equal(partFilesBefore.length, 1);
    const canceled = await api(ctx.baseUrl, ctx.token, 'DELETE', '/api/v1/transfers/' + id);
    assert.equal(canceled.status, 200);
    assert.equal((canceled.json?.data as Record<string, unknown>).status, 'canceled');
    const partFilesAfter = fs.readdirSync(path.join(ctx.rootDir, 'Projects')).filter((name) => name.endsWith('.part'));
    assert.deepEqual(partFilesAfter, []);
    const again = await api(ctx.baseUrl, ctx.token, 'DELETE', '/api/v1/transfers/' + id);
    assert.equal(again.status, 200);
    assert.equal((again.json?.data as Record<string, unknown>).status, 'canceled');
    const chunkAfterCancel = await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + id + '/chunk?offset=0', payload);
    assert.equal(chunkAfterCancel.status, 409);
    assert.equal((chunkAfterCancel.json?.error as { code: string }).code, 'transfer_state');

    const missing = await api(ctx.baseUrl, ctx.token, 'GET', '/api/v1/transfers/tr_missing');
    assert.equal(missing.status, 404);
    assert.equal((missing.json?.error as { code: string }).code, 'transfer_not_found');

    const badOffset = await api(ctx.baseUrl, ctx.token, 'PUT', '/api/v1/transfers/' + id + '/chunk?offset=abc', payload);
    assert.equal(badOffset.status, 409);

    const noAuth = await api(ctx.baseUrl, '', 'GET', '/api/v1/fs/roots');
    assert.equal(noAuth.status, 401);
    assert.equal((noAuth.json?.error as { code: string }).code, 'missing_token');

    const createdIds: string[] = [];
    for (let i = 0; i < 4; i++) {
      const res = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
        direction: 'download', root: 'downloads', path: 'Projects/notes.txt'
      });
      assert.equal(res.status, 200);
      createdIds.push(String((res.json?.data as Record<string, unknown>).transferId));
    }
    const fifth = await api(ctx.baseUrl, ctx.token, 'POST', '/api/v1/transfers', {
      direction: 'download', root: 'downloads', path: 'Projects/notes.txt'
    });
    assert.equal(fifth.status, 429);
    const fifthError = fifth.json?.error as { code: string; retryable: boolean };
    assert.equal(fifthError.code, 'transfer_limit_reached');
    assert.equal(fifthError.retryable, true);
    for (const activeId of createdIds) {
      await api(ctx.baseUrl, ctx.token, 'DELETE', '/api/v1/transfers/' + activeId);
    }
  });
});
