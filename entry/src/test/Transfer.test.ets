import { describe, it, expect } from '@ohos/hypium';
import { BridgeError, BridgeErrorKind, bridgeErrorFromResponse } from '../main/ets/network/BridgeError';
import {
  ChunkResult,
  DownloadCreateResult,
  TransferCompleteResult,
  TransferStateResult,
  UploadCreateResult
} from '../main/ets/network/BridgeTypes';
import {
  CancelFlag,
  DownloadChunkHandler,
  DownloadCreateInput,
  DownloadStreamResult,
  TransferGateway,
  UploadCreateInput
} from '../main/ets/network/TransferGateway';
import {
  applyRestartRecovery,
  CATEGORY_CHECKSUM,
  CATEGORY_LOCAL_READ,
  CATEGORY_NETWORK,
  CATEGORY_RESTART,
  CATEGORY_SKIPPED,
  CATEGORY_TIMEOUT,
  CATEGORY_UNAUTHORIZED,
  CATEGORY_FORBIDDEN,
  CATEGORY_NOT_FOUND,
  CATEGORY_SERVER,
  CATEGORY_STORAGE,
  cloneTask,
  ConflictDecision,
  createEmptyTask,
  DIRECTION_DOWNLOAD,
  DIRECTION_UPLOAD,
  keepBothName,
  POLICY_ASK,
  POLICY_CANCEL_BATCH,
  POLICY_KEEP_BOTH,
  POLICY_OVERWRITE,
  POLICY_SKIP,
  progressPercentOf,
  pruneTasks,
  STATUS_CANCELED,
  STATUS_COMPLETED,
  STATUS_FAILED,
  STATUS_PREPARING,
  STATUS_QUEUED,
  STATUS_TRANSFERRING,
  STATUS_VERIFYING,
  TransferTask
} from '../main/ets/models/Transfer';
import {
  ConflictRequest,
  DownloadHashResult,
  DownloadWriter,
  LocalFileStat,
  NewTransferInput,
  TransferAuthContext,
  TransferAuthProvider,
  TransferFileStore,
  TransferPersistence,
  TransferService
} from '../main/ets/services/TransferService';
import { classifyTransferError, TransferFailure } from '../main/ets/services/TransferErrors';
import { computeEtaSeconds, SpeedTracker } from '../main/ets/services/TransferMetrics';
import { Sha256Hasher } from '../main/ets/utils/Sha256';
import { sha256Hex } from '../main/ets/utils/Sha256';

function asciiBytes(text: string): number[] {
  const bytes: number[] = [];
  let index: number = 0;
  while (index < text.length) {
    bytes.push(text.charCodeAt(index) & 0xff);
    index += 1;
  }
  return bytes;
}

function bytesToArrayBuffer(bytes: number[]): ArrayBuffer {
  const buffer: ArrayBuffer = new ArrayBuffer(bytes.length);
  const view: Uint8Array = new Uint8Array(buffer);
  let index: number = 0;
  while (index < bytes.length) {
    view[index] = bytes[index];
    index += 1;
  }
  return buffer;
}

function arrayBufferToBytes(buffer: ArrayBuffer): number[] {
  const view: Uint8Array = new Uint8Array(buffer);
  const bytes: number[] = [];
  let index: number = 0;
  while (index < view.length) {
    bytes.push(view[index]);
    index += 1;
  }
  return bytes;
}

function bytesToUint8(bytes: number[]): Uint8Array {
  const view: Uint8Array = new Uint8Array(bytes.length);
  let index: number = 0;
  while (index < bytes.length) {
    view[index] = bytes[index];
    index += 1;
  }
  return view;
}

function bytesEqual(a: number[], b: number[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  let index: number = 0;
  while (index < a.length) {
    if (a[index] !== b[index]) {
      return false;
    }
    index += 1;
  }
  return true;
}

function bytesText(bytes: number[]): string {
  let out: string = '';
  let index: number = 0;
  while (index < bytes.length) {
    out += String.fromCharCode(bytes[index]);
    index += 1;
  }
  return out;
}

function copyTask(task: TransferTask): TransferTask {
  return cloneTask(task);
}

class FakePersistence implements TransferPersistence {
  stored: TransferTask[] = [];
  writeCount: number = 0;

  async read(): Promise<TransferTask[]> {
    const copy: TransferTask[] = [];
    let index: number = 0;
    while (index < this.stored.length) {
      copy.push(copyTask(this.stored[index]));
      index += 1;
    }
    return copy;
  }

  async write(tasks: TransferTask[]): Promise<void> {
    const copy: TransferTask[] = [];
    let index: number = 0;
    while (index < tasks.length) {
      copy.push(copyTask(tasks[index]));
      index += 1;
    }
    this.stored = copy;
    this.writeCount += 1;
  }
}

class FakeWriter implements DownloadWriter {
  bytes: number[] = [];
  finished: boolean = false;
  private readonly store: FakeFileStore;
  private readonly path: string;
  constructor(store: FakeFileStore, path: string, initial: number[]) {
    this.store = store;
    this.path = path;
    let index: number = 0;
    while (index < initial.length) {
      this.bytes.push(initial[index]);
      index += 1;
    }
  }
  write(data: ArrayBuffer): void {
    const addition: number[] = arrayBufferToBytes(data);
    let index: number = 0;
    while (index < addition.length) {
      this.bytes.push(addition[index]);
      index += 1;
    }
  }
  finish(): DownloadHashResult {
    this.finished = true;
    this.store.files.set(this.path, this.bytes.slice());
    const result: DownloadHashResult = { size: this.bytes.length, sha256: sha256Hex(bytesToUint8(this.bytes)) };
    return result;
  }
  abort(): void {
    this.finished = true;
    if (this.bytes.length > 0) {
      this.store.files.set(this.path, this.bytes.slice());
    }
  }
}

class FakeFileStore implements TransferFileStore {
  files: Map<string, number[]> = new Map<string, number[]>();
  tempWriters: Map<string, FakeWriter> = new Map<string, FakeWriter>();

  put(path: string, bytes: number[]): void {
    this.files.set(path, bytes);
  }

  async stat(path: string): Promise<LocalFileStat | undefined> {
    const bytes: number[] | undefined = this.files.get(path);
    if (bytes === undefined) {
      return undefined;
    }
    const result: LocalFileStat = { size: bytes.length, modifiedAtMs: 1700000000000 };
    return result;
  }

  async readChunk(path: string, offset: number, length: number): Promise<ArrayBuffer> {
    const bytes: number[] | undefined = this.files.get(path);
    if (bytes === undefined) {
      throw new Error('missing local file');
    }
    const slice: number[] = bytes.slice(offset, offset + length);
    return bytesToArrayBuffer(slice);
  }

  async hashFile(path: string): Promise<string> {
    const bytes: number[] | undefined = this.files.get(path);
    if (bytes === undefined) {
      throw new Error('missing local file');
    }
    return sha256Hex(bytesToUint8(bytes));
  }

  openDownloadWriter(tempPath: string, append: boolean): DownloadWriter {
    if (append) {
      const existing: number[] | undefined = this.files.get(tempPath);
      return new FakeWriter(this, tempPath, existing === undefined ? [] : existing);
    }
    return new FakeWriter(this, tempPath, []);
  }

  async commitDownload(tempPath: string, finalPath: string): Promise<void> {
    const bytes: number[] | undefined = this.files.get(tempPath);
    if (bytes !== undefined) {
      this.files.set(finalPath, bytes);
      this.files.delete(tempPath);
    }
  }

  async deleteFile(path: string): Promise<void> {
    this.files.delete(path);
  }
}

interface FakeUploadRecord {
  id: string;
  root: string;
  dir: string;
  name: string;
  size: number;
  sha256: string;
  received: number;
  bytes: number[];
}

interface FakeDownloadRecord {
  id: string;
  path: string;
  bytes: number[];
  sha256: string;
}

class FakeGateway implements TransferGateway {
  uploads: Map<string, FakeUploadRecord> = new Map<string, FakeUploadRecord>();
  downloads: Map<string, FakeDownloadRecord> = new Map<string, FakeDownloadRecord>();
  serverFiles: Map<string, number[]> = new Map<string, number[]>();
  conflictNames: string[] = [];
  uploadChunkSize: number = 4;
  uploadSeq: number = 0;
  downloadSeq: number = 0;
  createUploadCalls: UploadCreateInput[] = [];
  createDownloadCalls: DownloadCreateInput[] = [];
  putChunkOffsets: number[] = [];
  streamOffsets: number[] = [];
  cancelCalls: string[] = [];
  createOrder: string[] = [];
  completeOrder: string[] = [];
  putChunkFailuresLeft: number = 0;
  failChunkOffset: number = -1;
  putChunkError: BridgeError | undefined = undefined;
  completeFailuresLeft: number = 0;
  completeError: BridgeError | undefined = undefined;
  streamFailuresLeft: number = 0;
  corruptOnce: boolean = false;
  cancelHook: (() => void) | undefined = undefined;
  cancelHookFired: boolean = false;
  dropFirstUploadAfterChunk: boolean = false;

  async createUpload(host: string, port: number, caPath: string, token: string,
    request: UploadCreateInput): Promise<UploadCreateResult> {
    this.createUploadCalls.push(request);
    if (request.conflictPolicy === '' && this.conflictNames.indexOf(request.name) >= 0) {
      const error: BridgeError = new BridgeError(BridgeErrorKind.Http, 'Target file exists', 409, 'conflict', false);
      error.existingSize = 10;
      error.existingModifiedAt = '2026-12-19T08:00:00.000Z';
      throw error;
    }
    this.uploadSeq += 1;
    const id: string = 'tr_up_' + this.uploadSeq.toString();
    const finalPath: string = request.dir + '/' + request.name;
    const record: FakeUploadRecord = {
      id: id,
      root: request.root,
      dir: request.dir,
      name: request.name,
      size: request.size,
      sha256: request.sha256,
      received: 0,
      bytes: []
    };
    this.uploads.set(id, record);
    this.createOrder.push(request.name);
    const result: UploadCreateResult = {
      transferId: id,
      chunkSize: this.uploadChunkSize,
      maxChunkSize: 4194304,
      remotePath: finalPath,
      receivedBytes: 0,
      totalBytes: request.size
    };
    return result;
  }

  async createDownload(host: string, port: number, caPath: string, token: string,
    request: DownloadCreateInput): Promise<DownloadCreateResult> {
    this.createDownloadCalls.push(request);
    const key: string = request.root + ':' + request.path;
    const bytes: number[] | undefined = this.serverFiles.get(key);
    if (bytes === undefined) {
      throw new BridgeError(BridgeErrorKind.Http, 'File not found', 404, 'file_not_found', false);
    }
    this.downloadSeq += 1;
    const id: string = 'tr_down_' + this.downloadSeq.toString();
    const sha: string = sha256Hex(bytesToUint8(bytes));
    const record: FakeDownloadRecord = { id: id, path: request.path, bytes: bytes, sha256: sha };
    this.downloads.set(id, record);
    const result: DownloadCreateResult = {
      transferId: id,
      status: 'ready',
      size: bytes.length,
      sha256: sha,
      modifiedAt: '2026-12-19T08:00:00.000Z'
    };
    return result;
  }

  async getTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<TransferStateResult> {
    const record: FakeUploadRecord | undefined = this.uploads.get(transferId);
    if (record === undefined) {
      throw new BridgeError(BridgeErrorKind.Http, 'Transfer not found', 404, 'transfer_not_found', false);
    }
    const result: TransferStateResult = {
      transferId: record.id,
      direction: 'upload',
      status: 'transferring',
      size: record.size,
      receivedBytes: record.received,
      sha256: record.sha256,
      remotePath: record.dir + '/' + record.name
    };
    return result;
  }

  async putChunk(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    data: ArrayBuffer): Promise<ChunkResult> {
    this.putChunkOffsets.push(offset);
    if (this.failChunkOffset >= 0 && this.failChunkOffset === offset) {
      this.failChunkOffset = -1;
      const offsetError: BridgeError | undefined = this.putChunkError;
      throw offsetError === undefined ? new BridgeError(BridgeErrorKind.Connection, 'Network dropped', 0, 'connection', true) : offsetError;
    }
    if (this.putChunkFailuresLeft > 0) {
      this.putChunkFailuresLeft -= 1;
      const error: BridgeError | undefined = this.putChunkError;
      throw error === undefined ? new BridgeError(BridgeErrorKind.Connection, 'Network dropped', 0, 'connection', true) : error;
    }
    const record: FakeUploadRecord | undefined = this.uploads.get(transferId);
    if (record === undefined) {
      throw new BridgeError(BridgeErrorKind.Http, 'Transfer not found', 404, 'transfer_not_found', false);
    }
    if (record.received !== offset) {
      const error: BridgeError = new BridgeError(BridgeErrorKind.Http, 'Offset mismatch', 409, 'offset_mismatch', false);
      error.expectedOffset = record.received;
      throw error;
    }
    const chunk: number[] = arrayBufferToBytes(data);
    let index: number = 0;
    while (index < chunk.length) {
      record.bytes.push(chunk[index]);
      index += 1;
    }
    record.received += chunk.length;
    const result: ChunkResult = {
      transferId: record.id,
      receivedBytes: record.received,
      nextOffset: record.received,
      totalBytes: record.size
    };
    return result;
  }

  async completeTransfer(host: string, port: number, caPath: string, token: string, transferId: string,
    sha256: string): Promise<TransferCompleteResult> {
    if (this.completeFailuresLeft > 0) {
      this.completeFailuresLeft -= 1;
      const error: BridgeError | undefined = this.completeError;
      throw error === undefined ? new BridgeError(BridgeErrorKind.Http, 'Checksum mismatch', 422, 'checksum_mismatch', false) : error;
    }
    const upload: FakeUploadRecord | undefined = this.uploads.get(transferId);
    if (upload !== undefined) {
      const actual: string = sha256Hex(bytesToUint8(upload.bytes));
      if (actual !== sha256 || actual !== upload.sha256) {
        throw new BridgeError(BridgeErrorKind.Http, 'Checksum mismatch', 422, 'checksum_mismatch', false);
      }
      const remotePath: string = upload.dir + '/' + upload.name;
      this.serverFiles.set(remotePath, upload.bytes.slice());
      this.completeOrder.push(upload.name);
      const result: TransferCompleteResult = {
        transferId: upload.id,
        status: 'completed',
        remotePath: remotePath,
        size: upload.size,
        sha256: actual,
        verified: true,
        completedAt: '2026-12-20T00:00:00.000Z'
      };
      return result;
    }
    const download: FakeDownloadRecord | undefined = this.downloads.get(transferId);
    if (download !== undefined) {
      if (download.sha256 !== sha256) {
        throw new BridgeError(BridgeErrorKind.Http, 'Checksum mismatch', 422, 'checksum_mismatch', false);
      }
      this.completeOrder.push(download.path);
      const result: TransferCompleteResult = {
        transferId: download.id,
        status: 'completed',
        remotePath: download.path,
        size: download.bytes.length,
        sha256: download.sha256,
        verified: true,
        completedAt: '2026-12-20T00:00:00.000Z'
      };
      return result;
    }
    throw new BridgeError(BridgeErrorKind.Http, 'Transfer not found', 404, 'transfer_not_found', false);
  }

  async cancelTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<void> {
    this.cancelCalls.push(transferId);
  }

  async streamDownload(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    cancel: CancelFlag, onChunk: DownloadChunkHandler): Promise<DownloadStreamResult> {
    this.streamOffsets.push(offset);
    const record: FakeDownloadRecord | undefined = this.downloads.get(transferId);
    if (record === undefined) {
      throw new BridgeError(BridgeErrorKind.Http, 'Transfer not found', 404, 'transfer_not_found', false);
    }
    let bytes: number[] = record.bytes.slice();
    if (this.corruptOnce && bytes.length > 0) {
      this.corruptOnce = false;
      bytes[bytes.length - 1] = (bytes[bytes.length - 1] + 1) & 0xff;
    }
    if (this.streamFailuresLeft > 0) {
      this.streamFailuresLeft -= 1;
      const end: number = Math.min(bytes.length, offset + 4);
      if (end > offset) {
        onChunk(bytesToArrayBuffer(bytes.slice(offset, end)));
      }
      throw new BridgeError(BridgeErrorKind.Connection, 'Download interrupted', 0, 'connection', true);
    }
    let position: number = offset;
    while (position < bytes.length) {
      if (cancel.isCancelled()) {
        throw new BridgeError(BridgeErrorKind.Http, 'Transfer cancelled', 0, 'canceled', false);
      }
      const end: number = Math.min(bytes.length, position + this.uploadChunkSize);
      onChunk(bytesToArrayBuffer(bytes.slice(position, end)));
      position = end;
      if (this.cancelHook !== undefined && !this.cancelHookFired) {
        this.cancelHookFired = true;
        this.cancelHook();
      }
      if (cancel.isCancelled()) {
        throw new BridgeError(BridgeErrorKind.Http, 'Transfer cancelled', 0, 'canceled', false);
      }
    }
    const result: DownloadStreamResult = { statusCode: offset > 0 ? 206 : 200 };
    return result;
  }
}

class FakeAuthProvider implements TransferAuthProvider {
  allowed: Map<string, TransferAuthContext> = new Map<string, TransferAuthContext>();

  constructor() {
    this.allowed.set('dev_1', { host: '192.168.2.11', port: 4098, caPath: '/sandbox/certs/dev_1.pem', token: 'tok_secret' });
    this.allowed.set('dev_2', { host: '192.168.2.12', port: 4098, caPath: '/sandbox/certs/dev_2.pem', token: 'tok_secret_2' });
  }

  async resolve(deviceId: string): Promise<TransferAuthContext | undefined> {
    return this.allowed.get(deviceId);
  }
}

class FakeConflictResolver {
  decisions: ConflictDecision[] = [];
  requests: ConflictRequest[] = [];
  async resolve(request: ConflictRequest): Promise<ConflictDecision> {
    this.requests.push(request);
    if (this.decisions.length > 0) {
      const decision: ConflictDecision = this.decisions.shift() as ConflictDecision;
      return decision;
    }
    const fallback: ConflictDecision = { policy: POLICY_KEEP_BOTH, applyToRest: false };
    return fallback;
  }
}

interface EngineFixture {
  service: TransferService;
  gateway: FakeGateway;
  files: FakeFileStore;
  persistence: FakePersistence;
  auth: FakeAuthProvider;
  delays: number[];
  statuses: string[];
  resolver: FakeConflictResolver;
  nowMs: () => number;
  setNow: (value: number) => void;
}

function makeFixture(): EngineFixture {
  const gateway: FakeGateway = new FakeGateway();
  const files: FakeFileStore = new FakeFileStore();
  const persistence: FakePersistence = new FakePersistence();
  const auth: FakeAuthProvider = new FakeAuthProvider();
  const delays: number[] = [];
  const statuses: string[] = [];
  const resolver: FakeConflictResolver = new FakeConflictResolver();
  let currentNow: number = 1700000000000;
  const nowFn: () => number = (): number => {
    currentNow += 10;
    return currentNow;
  };
  const delayFn: (ms: number) => Promise<void> = async (ms: number): Promise<void> => {
    delays.push(ms);
  };
  const service: TransferService = new TransferService(gateway, files, persistence, auth, nowFn, delayFn);
  service.addListener((): void => {
    const tasks: TransferTask[] = service.list();
    let index: number = 0;
    while (index < tasks.length) {
      const status: string = tasks[index].status;
      if (statuses.length === 0 || statuses[statuses.length - 1] !== status) {
        statuses.push(status);
      }
      index += 1;
    }
  });
  service.setConflictResolver((request: ConflictRequest): Promise<ConflictDecision> => resolver.resolve(request));
  const fixture: EngineFixture = {
    service: service,
    gateway: gateway,
    files: files,
    persistence: persistence,
    auth: auth,
    delays: delays,
    statuses: statuses,
    resolver: resolver,
    nowMs: nowFn,
    setNow: (value: number): void => {
      currentNow = value;
    }
  };
  return fixture;
}

function uploadInput(name: string, localPath: string, batchId: string): NewTransferInput {
  const input: NewTransferInput = {
    direction: DIRECTION_UPLOAD,
    deviceId: 'dev_1',
    deviceName: '测试电脑',
    root: 'downloads',
    dir: 'Downloads',
    remotePath: '',
    fileName: name,
    localPath: localPath,
    batchId: batchId
  };
  return input;
}

function downloadInput(remotePath: string, localPath: string, batchId: string): NewTransferInput {
  const input: NewTransferInput = {
    direction: DIRECTION_DOWNLOAD,
    deviceId: 'dev_1',
    deviceName: '测试电脑',
    root: 'downloads',
    dir: 'Downloads',
    remotePath: remotePath,
    fileName: remotePath.substring(remotePath.lastIndexOf('/') + 1),
    localPath: localPath,
    batchId: batchId
  };
  return input;
}

function findTask(service: TransferService, id: string): TransferTask {
  const task: TransferTask | undefined = service.getTask(id);
  if (task === undefined) {
    return createEmptyTask();
  }
  return task;
}

export default function transferTest() {
  describe('transferPureHelpers', () => {
    it('incrementalSha256MatchesOneShot', 0, () => {
      const payload: string = 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq';
      const hasher: Sha256Hasher = new Sha256Hasher();
      const bytes: Uint8Array = bytesToUint8(asciiBytes(payload));
      hasher.update(bytes.slice(0, 7));
      hasher.update(bytes.slice(7, 30));
      hasher.update(bytes.slice(30));
      expect(hasher.digestHex()).assertEqual(sha256Hex(bytes));
      const empty: Sha256Hasher = new Sha256Hasher();
      expect(empty.digestHex()).assertEqual(sha256Hex(new Uint8Array(0)));
    });

    it('computesKeepBothNamesProgressAndPruning', 0, () => {
      expect(keepBothName('report.pdf', 1)).assertEqual('report (1).pdf');
      expect(keepBothName('report.pdf', 2)).assertEqual('report (2).pdf');
      expect(keepBothName('README', 1)).assertEqual('README (1)');
      expect(keepBothName('.hidden', 1)).assertEqual('.hidden (1)');
      expect(progressPercentOf(50, 100)).assertEqual(50);
      expect(progressPercentOf(100, 100)).assertEqual(100);
      expect(progressPercentOf(5, 0)).assertEqual(0);
      const tasks: TransferTask[] = [];
      let index: number = 0;
      while (index < 103) {
        const task: TransferTask = createEmptyTask();
        task.id = 't' + index.toString();
        task.status = index < 3 ? STATUS_QUEUED : STATUS_COMPLETED;
        task.completedAt = 1000 + index;
        task.updatedAt = 1000 + index;
        tasks.push(task);
        index += 1;
      }
      const pruned: TransferTask[] = pruneTasks(tasks);
      expect(pruned.length).assertEqual(100);
      expect(pruned.some((t: TransferTask): boolean => t.id === 't0')).assertTrue();
      expect(pruned.some((t: TransferTask): boolean => t.id === 't3')).assertFalse();
      expect(pruned.some((t: TransferTask): boolean => t.id === 't102')).assertTrue();
    });

    it('appliesRestartRecoveryBoundary', 0, () => {
      const active: TransferTask = createEmptyTask();
      active.id = 'a';
      active.status = STATUS_TRANSFERRING;
      const verifying: TransferTask = createEmptyTask();
      verifying.id = 'v';
      verifying.status = STATUS_VERIFYING;
      const done: TransferTask = createEmptyTask();
      done.id = 'd';
      done.status = STATUS_COMPLETED;
      done.completedAt = 500;
      const canceled: TransferTask = createEmptyTask();
      canceled.id = 'c';
      canceled.status = STATUS_CANCELED;
      const recovered: TransferTask[] = applyRestartRecovery([active, verifying, done, canceled], 9999);
      expect(recovered[0].status).assertEqual(STATUS_FAILED);
      expect(recovered[0].errorCategory).assertEqual(CATEGORY_RESTART);
      expect(recovered[0].updatedAt).assertEqual(9999);
      expect(recovered[1].status).assertEqual(STATUS_FAILED);
      expect(recovered[2].status).assertEqual(STATUS_COMPLETED);
      expect(recovered[2].completedAt).assertEqual(500);
      expect(recovered[3].status).assertEqual(STATUS_CANCELED);
    });

    it('computesSpeedOverWindowAndEta', 0, () => {
      const tracker: SpeedTracker = new SpeedTracker(3000);
      tracker.reset(0, 1000);
      expect(tracker.speedBytesPerSec(1300)).assertEqual(0);
      tracker.add(1024 * 1024, 2000);
      expect(tracker.speedBytesPerSec(2000)).assertEqual(1024 * 1024);
      tracker.add(4 * 1024 * 1024, 4000);
      expect(tracker.speedBytesPerSec(4000)).assertEqual(Math.round((4 * 1024 * 1024 * 1000) / 3000));
      const empty: SpeedTracker = new SpeedTracker();
      expect(empty.speedBytesPerSec(5000)).assertEqual(0);
      expect(computeEtaSeconds(2500, 1000)).assertEqual(3);
      expect(computeEtaSeconds(0, 1000)).assertEqual(-1);
      expect(computeEtaSeconds(100, 0)).assertEqual(-1);
      expect(computeEtaSeconds(1, 1000)).assertEqual(1);
    });

    it('classifiesTransferErrorsByCategory', 0, () => {
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Config, 'x', 401, 'invalid_token', false)).category)
        .assertEqual(CATEGORY_UNAUTHORIZED);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Http, 'x', 403, 'permission_denied', false)).category)
        .assertEqual(CATEGORY_FORBIDDEN);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Http, 'x', 404, 'file_not_found', false)).category)
        .assertEqual(CATEGORY_NOT_FOUND);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Http, 'x', 422, 'checksum_mismatch', false)).category)
        .assertEqual(CATEGORY_CHECKSUM);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Http, 'x', 507, 'insufficient_storage', false)).category)
        .assertEqual(CATEGORY_STORAGE);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Http, 'x', 500, 'internal_error', true)).category)
        .assertEqual(CATEGORY_SERVER);
      expect(classifyTransferError(new BridgeError(BridgeErrorKind.Timeout, 'x', 0, 'timeout', true)).category)
        .assertEqual(CATEGORY_TIMEOUT);
      const network = classifyTransferError(new BridgeError(BridgeErrorKind.Connection, 'x', 0, 'connection', true));
      expect(network.category).assertEqual(CATEGORY_NETWORK);
      expect(network.autoRetry).assertTrue();
      const local = classifyTransferError(new TransferFailure(CATEGORY_LOCAL_READ, 'missing'));
      expect(local.category).assertEqual(CATEGORY_LOCAL_READ);
      expect(local.autoRetry).assertFalse();
      expect(classifyTransferError(new Error('boom')).category).assertEqual('protocol');
    });

    it('parsesConflictAndOffsetErrorDetails', 0, () => {
      const conflict: BridgeError = bridgeErrorFromResponse(409,
        '{"error":{"code":"conflict","message":"exists","retryable":false,"details":{"existing":{"name":"a.txt","size":42,"modifiedAt":"2026-12-19T08:00:00.000Z"}}}}');
      expect(conflict.code).assertEqual('conflict');
      expect(conflict.existingSize).assertEqual(42);
      expect(conflict.existingModifiedAt).assertEqual('2026-12-19T08:00:00.000Z');
      const offset: BridgeError = bridgeErrorFromResponse(409,
        '{"error":{"code":"offset_mismatch","message":"offset","retryable":false,"details":{"expectedOffset":512}}}');
      expect(offset.expectedOffset).assertEqual(512);
    });
  });

  describe('transferUploadEngine', () => {
    it('runsSerialUploadToCompletionWithExpectedStateMachine', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const data: number[] = asciiBytes('abcdefghij');
      fixture.files.put('/sandbox/upload/a.txt', data);
      const first: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_a'));
      const second: TransferTask = await fixture.service.enqueue(uploadInput('b.txt', '/sandbox/upload/a.txt', 'batch_a'));
      await fixture.service.whenIdle();
      const doneFirst: TransferTask = findTask(fixture.service, first.id);
      const doneSecond: TransferTask = findTask(fixture.service, second.id);
      expect(doneFirst.status).assertEqual(STATUS_COMPLETED);
      expect(doneFirst.verified).assertTrue();
      expect(doneFirst.sizeBytes).assertEqual(10);
      expect(doneFirst.transferredBytes).assertEqual(10);
      expect(doneFirst.sha256).assertEqual(sha256Hex(bytesToUint8(data)));
      expect(doneFirst.remotePath).assertEqual('Downloads/a.txt');
      expect(doneSecond.status).assertEqual(STATUS_COMPLETED);
      expect(fixture.gateway.createOrder).assertDeepEquals(['a.txt', 'b.txt']);
      expect(fixture.gateway.completeOrder).assertDeepEquals(['a.txt', 'b.txt']);
      expect(fixture.gateway.putChunkOffsets).assertDeepEquals([0, 4, 8, 0, 4, 8]);
      expect(fixture.gateway.createUploadCalls.length).assertEqual(2);
      expect(fixture.gateway.createUploadCalls[0].conflictPolicy).assertEqual('');
      expect(fixture.gateway.createUploadCalls[0].name).assertEqual('a.txt');
      expect(fixture.gateway.createUploadCalls[0].size).assertEqual(10);
      expect(fixture.persistence.stored.length).assertEqual(2);
      expect(fixture.statuses.indexOf(STATUS_PREPARING) >= 0).assertTrue();
      expect(fixture.statuses.indexOf(STATUS_TRANSFERRING) >= 0).assertTrue();
      expect(fixture.statuses.indexOf(STATUS_VERIFYING) >= 0).assertTrue();
      expect(fixture.statuses.indexOf(STATUS_COMPLETED) >= 0).assertTrue();
      const serverData: number[] | undefined = fixture.gateway.serverFiles.get('Downloads/a.txt');
      expect(serverData !== undefined && bytesEqual(serverData, data)).assertTrue();
    });

    it('autoRetriesNetworkFailureAndResumesFromServerOffset', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.failChunkOffset = 4;
      const task: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_r'));
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(fixture.delays).assertDeepEquals([2000]);
      expect(fixture.gateway.putChunkOffsets).assertDeepEquals([0, 4, 4, 8]);
      expect(fixture.gateway.createUploadCalls.length).assertEqual(1);
    });

    it('failsAfterTwoAutoRetriesThenManualRetrySucceeds', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.putChunkFailuresLeft = 8;
      const task: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_f'));
      await fixture.service.whenIdle();
      const failed: TransferTask = findTask(fixture.service, task.id);
      expect(failed.status).assertEqual(STATUS_FAILED);
      expect(failed.errorCategory).assertEqual(CATEGORY_NETWORK);
      expect(fixture.delays).assertDeepEquals([2000, 4000]);
      fixture.gateway.putChunkFailuresLeft = 0;
      const retried: boolean = await fixture.service.retryTask(task.id);
      expect(retried).assertTrue();
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(done.verified).assertTrue();
    });

    it('doesNotAutoRetryUnauthorizedAndFailsTask', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.putChunkFailuresLeft = 1;
      fixture.gateway.putChunkError = new BridgeError(BridgeErrorKind.Config, 'invalid token', 401, 'invalid_token', false);
      const task: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_u'));
      await fixture.service.whenIdle();
      const failed: TransferTask = findTask(fixture.service, task.id);
      expect(failed.status).assertEqual(STATUS_FAILED);
      expect(failed.errorCategory).assertEqual(CATEGORY_UNAUTHORIZED);
      expect(fixture.delays.length).assertEqual(0);
      const noAuth: TransferTask = await fixture.service.enqueue({
        direction: DIRECTION_UPLOAD,
        deviceId: 'unknown',
        deviceName: '离线',
        root: 'downloads',
        dir: 'Downloads',
        remotePath: '',
        fileName: 'x.txt',
        localPath: '/sandbox/upload/a.txt',
        batchId: ''
      });
      await fixture.service.whenIdle();
      expect(findTask(fixture.service, noAuth.id).errorCategory).assertEqual(CATEGORY_UNAUTHORIZED);
    });

    it('resetsRemoteTaskOnChecksumFailureAndRetriesFromZero', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.completeFailuresLeft = 1;
      fixture.gateway.completeError = new BridgeError(BridgeErrorKind.Http, 'checksum mismatch', 422, 'checksum_mismatch', false);
      const task: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_c'));
      await fixture.service.whenIdle();
      const failed: TransferTask = findTask(fixture.service, task.id);
      expect(failed.status).assertEqual(STATUS_FAILED);
      expect(failed.errorCategory).assertEqual(CATEGORY_CHECKSUM);
      expect(failed.transferredBytes).assertEqual(0);
      expect(failed.remoteTransferId).assertEqual('');
      expect(fixture.gateway.cancelCalls.length).assertEqual(1);
      fixture.gateway.putChunkOffsets = [];
      expect(await fixture.service.retryTask(task.id)).assertTrue();
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(fixture.gateway.putChunkOffsets).assertDeepEquals([0, 4, 8]);
      expect(fixture.gateway.createUploadCalls.length).assertEqual(2);
    });

    it('resolvesConflictKeepBothAndAppliesToRestOfBatch', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.conflictNames = ['same.txt'];
      fixture.gateway.completeFailuresLeft = 0;
      // first task learns keepBoth via dialog, second reuses the batch decision
      const first: TransferTask = await fixture.service.enqueue(uploadInput('same.txt', '/sandbox/upload/a.txt', 'batch_k'));
      const second: TransferTask = await fixture.service.enqueue(uploadInput('same.txt', '/sandbox/upload/a.txt', 'batch_k'));
      const decision: ConflictDecision = { policy: POLICY_KEEP_BOTH, applyToRest: true };
      fixture.resolver.decisions.push(decision);
      await fixture.service.whenIdle();
      expect(findTask(fixture.service, first.id).status).assertEqual(STATUS_COMPLETED);
      expect(findTask(fixture.service, second.id).status).assertEqual(STATUS_COMPLETED);
      expect(fixture.resolver.requests.length).assertEqual(1);
      expect(fixture.resolver.requests[0].fileName).assertEqual('same.txt');
      expect(fixture.resolver.requests[0].existingSize).assertEqual(10);
      expect(fixture.resolver.requests[0].existingDate).assertEqual('2026-12-19');
      expect(fixture.gateway.createUploadCalls[0].conflictPolicy).assertEqual('');
      expect(fixture.gateway.createUploadCalls[1].conflictPolicy).assertEqual(POLICY_KEEP_BOTH);
      expect(fixture.gateway.createUploadCalls[2].conflictPolicy).assertEqual(POLICY_KEEP_BOTH);
    });

    it('skipsConflictingTaskAndContinuesNext', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.conflictNames = ['same.txt'];
      const decision: ConflictDecision = { policy: POLICY_SKIP, applyToRest: false };
      fixture.resolver.decisions.push(decision);
      const first: TransferTask = await fixture.service.enqueue(uploadInput('same.txt', '/sandbox/upload/a.txt', 'batch_s'));
      const second: TransferTask = await fixture.service.enqueue(uploadInput('other.txt', '/sandbox/upload/a.txt', 'batch_s'));
      await fixture.service.whenIdle();
      const skipped: TransferTask = findTask(fixture.service, first.id);
      const completed: TransferTask = findTask(fixture.service, second.id);
      expect(skipped.status).assertEqual(STATUS_CANCELED);
      expect(skipped.errorCategory).assertEqual(CATEGORY_SKIPPED);
      expect(completed.status).assertEqual(STATUS_COMPLETED);
      expect(await fixture.service.retryTask(first.id)).assertFalse();
    });

    it('cancelsWholeBatchOnConflictCancelBatch', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      fixture.gateway.conflictNames = ['same.txt'];
      const batchDecision: ConflictDecision = { policy: POLICY_CANCEL_BATCH, applyToRest: false };
      fixture.resolver.decisions.push(batchDecision);
      const first: TransferTask = await fixture.service.enqueue(uploadInput('same.txt', '/sandbox/upload/a.txt', 'batch_x'));
      const sameBatch: TransferTask = await fixture.service.enqueue(uploadInput('later.txt', '/sandbox/upload/a.txt', 'batch_x'));
      fixture.resolver.decisions.push({ policy: POLICY_KEEP_BOTH, applyToRest: false });
      const otherBatch: TransferTask = await fixture.service.enqueue(uploadInput('other.txt', '/sandbox/upload/a.txt', 'batch_y'));
      await fixture.service.whenIdle();
      expect(findTask(fixture.service, first.id).status).assertEqual(STATUS_CANCELED);
      expect(findTask(fixture.service, sameBatch.id).status).assertEqual(STATUS_CANCELED);
      expect(findTask(fixture.service, otherBatch.id).status).assertEqual(STATUS_COMPLETED);
    });

    it('removesOnlyTerminalTasks', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      fixture.files.put('/sandbox/upload/a.txt', asciiBytes('abcdefghij'));
      const task: TransferTask = await fixture.service.enqueue(uploadInput('a.txt', '/sandbox/upload/a.txt', 'batch_m'));
      expect(await fixture.service.removeTask(task.id)).assertFalse();
      await fixture.service.whenIdle();
      expect(await fixture.service.removeTask(task.id)).assertTrue();
      expect(fixture.service.list().length).assertEqual(0);
    });
  });

  describe('transferDownloadEngine', () => {
    it('downloadsVerifiesAndCommitsToSandbox', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('0123456789');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_d'));
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(done.verified).assertTrue();
      expect(done.sizeBytes).assertEqual(10);
      expect(done.transferredBytes).assertEqual(10);
      expect(done.sha256).assertEqual(sha256Hex(bytesToUint8(remote)));
      expect(fixture.gateway.streamOffsets).assertDeepEquals([0]);
      expect(fixture.gateway.completeOrder).assertDeepEquals(['Documents/photo.bin']);
      const stored: number[] | undefined = fixture.files.files.get('/sandbox/downloads/dev_1/photo.bin');
      expect(stored !== undefined && bytesEqual(stored, remote)).assertTrue();
      expect(fixture.files.files.has('/sandbox/downloads/dev_1/photo.bin.part')).assertFalse();
    });

    it('resumesDownloadWithRangeAfterNetworkDrop', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('0123456789');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      fixture.gateway.streamFailuresLeft = 1;
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_dr'));
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(done.verified).assertTrue();
      expect(fixture.delays).assertDeepEquals([2000]);
      expect(fixture.gateway.streamOffsets).assertDeepEquals([0, 4]);
      const stored: number[] | undefined = fixture.files.files.get('/sandbox/downloads/dev_1/photo.bin');
      expect(stored !== undefined && bytesEqual(stored, remote)).assertTrue();
    });

    it('renamesDownloadOnLocalConflictKeepBoth', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('NEWDATA');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      fixture.files.put('/sandbox/downloads/dev_1/photo.bin', asciiBytes('OLD'));
      const decision: ConflictDecision = { policy: POLICY_KEEP_BOTH, applyToRest: false };
      fixture.resolver.decisions.push(decision);
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_lc'));
      await fixture.service.whenIdle();
      const done: TransferTask = findTask(fixture.service, task.id);
      expect(done.status).assertEqual(STATUS_COMPLETED);
      expect(done.fileName).assertEqual('photo (1).bin');
      expect(done.localPath).assertEqual('/sandbox/downloads/dev_1/photo (1).bin');
      expect(fixture.resolver.requests.length).assertEqual(1);
      expect(fixture.resolver.requests[0].existingSize).assertEqual(3);
      const original: number[] | undefined = fixture.files.files.get('/sandbox/downloads/dev_1/photo.bin');
      expect(original !== undefined && bytesText(original) === 'OLD').assertTrue();
      const renamed: number[] | undefined = fixture.files.files.get('/sandbox/downloads/dev_1/photo (1).bin');
      expect(renamed !== undefined && bytesEqual(renamed, remote)).assertTrue();
    });

    it('overwritesExistingLocalFileWhenChosen', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('NEWDATA');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      fixture.files.put('/sandbox/downloads/dev_1/photo.bin', asciiBytes('OLD'));
      const decision: ConflictDecision = { policy: POLICY_OVERWRITE, applyToRest: false };
      fixture.resolver.decisions.push(decision);
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_lc2'));
      await fixture.service.whenIdle();
      expect(findTask(fixture.service, task.id).status).assertEqual(STATUS_COMPLETED);
      const finalBytes: number[] | undefined = fixture.files.files.get('/sandbox/downloads/dev_1/photo.bin');
      expect(finalBytes !== undefined && bytesEqual(finalBytes, remote)).assertTrue();
    });

    it('failsChecksumDeletesPartAndRetryRestartsFromZero', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('0123456789');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      fixture.gateway.corruptOnce = true;
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_cs'));
      await fixture.service.whenIdle();
      const failed: TransferTask = findTask(fixture.service, task.id);
      expect(failed.status).assertEqual(STATUS_FAILED);
      expect(failed.errorCategory).assertEqual(CATEGORY_CHECKSUM);
      expect(fixture.files.files.has('/sandbox/downloads/dev_1/photo.bin')).assertFalse();
      expect(fixture.files.files.has('/sandbox/downloads/dev_1/photo.bin.part')).assertFalse();
      expect(failed.transferredBytes).assertEqual(0);
      fixture.gateway.streamOffsets = [];
      expect(await fixture.service.retryTask(task.id)).assertTrue();
      await fixture.service.whenIdle();
      expect(findTask(fixture.service, task.id).status).assertEqual(STATUS_COMPLETED);
      expect(fixture.gateway.streamOffsets).assertDeepEquals([0]);
    });

    it('cancelsActiveDownloadAndReleasesRemoteTask', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const remote: number[] = asciiBytes('0123456789');
      fixture.gateway.serverFiles.set('downloads:Documents/photo.bin', remote);
      const task: TransferTask = await fixture.service.enqueue(downloadInput('Documents/photo.bin',
        '/sandbox/downloads/dev_1/photo.bin', 'batch_cancel'));
      fixture.gateway.cancelHook = (): void => {
        fixture.service.cancelTask(task.id);
      };
      await fixture.service.whenIdle();
      const canceled: TransferTask = findTask(fixture.service, task.id);
      expect(canceled.status).assertEqual(STATUS_CANCELED);
      expect(fixture.gateway.cancelCalls.length).assertEqual(1);
      expect(fixture.gateway.cancelCalls[0]).assertEqual('tr_down_1');
      expect(fixture.files.files.has('/sandbox/downloads/dev_1/photo.bin')).assertFalse();
    });

    it('recoversPersistedTasksOnRestart', 0, async () => {
      const fixture: EngineFixture = makeFixture();
      const active: TransferTask = createEmptyTask();
      active.id = 'old_active';
      active.direction = DIRECTION_DOWNLOAD;
      active.deviceId = 'dev_1';
      active.status = STATUS_TRANSFERRING;
      const completed: TransferTask = createEmptyTask();
      completed.id = 'old_done';
      completed.direction = DIRECTION_UPLOAD;
      completed.deviceId = 'dev_1';
      completed.status = STATUS_COMPLETED;
      completed.completedAt = 500;
      fixture.persistence.stored = [active, completed];
      fixture.persistence.writeCount = 0;
      const loaded: TransferTask[] = await fixture.service.load();
      expect(loaded.length).assertEqual(2);
      expect(loaded[0].status).assertEqual(STATUS_FAILED);
      expect(loaded[0].errorCategory).assertEqual(CATEGORY_RESTART);
      expect(loaded[1].status).assertEqual(STATUS_COMPLETED);
      expect(fixture.persistence.writeCount).assertEqual(1);
    });
  });
}
