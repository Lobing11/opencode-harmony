import { BridgeError } from '../network/BridgeError';
import { DownloadChunkHandler, CancelFlag, TransferGateway, UploadCreateInput } from '../network/TransferGateway';
import { TransferCompleteResult } from '../network/BridgeTypes';
import {
  applyRestartRecovery,
  CATEGORY_CHECKSUM,
  CATEGORY_LOCAL_READ,
  CATEGORY_NONE,
  CATEGORY_SKIPPED,
  CATEGORY_STORAGE,
  CATEGORY_UNAUTHORIZED,
  cloneTask,
  cloneTasks,
  ConflictDecision,
  DEFAULT_CHUNK_SIZE,
  DEFAULT_UPLOAD_DIR,
  DIRECTION_UPLOAD,
  isActiveStatus,
  keepBothName,
  MAX_AUTO_RETRIES,
  POLICY_ASK,
  POLICY_CANCEL_BATCH,
  POLICY_KEEP_BOTH,
  POLICY_OVERWRITE,
  POLICY_SKIP,
  pruneTasks,
  STATUS_CANCELED,
  STATUS_COMPLETED,
  STATUS_FAILED,
  STATUS_PREPARING,
  STATUS_QUEUED,
  STATUS_TRANSFERRING,
  STATUS_VERIFYING,
  TransferTask
} from '../models/Transfer';
import { classifyTransferError, TransferFailure } from './TransferErrors';

export interface TransferAuthContext {
  host: string;
  port: number;
  caPath: string;
  token: string;
}

export interface TransferAuthProvider {
  resolve(deviceId: string): Promise<TransferAuthContext | undefined>;
}

export interface TransferPersistence {
  read(): Promise<TransferTask[]>;
  write(tasks: TransferTask[]): Promise<void>;
}

export interface LocalFileStat {
  size: number;
  modifiedAtMs: number;
}

export interface DownloadHashResult {
  size: number;
  sha256: string;
}

export interface DownloadWriter {
  write(data: ArrayBuffer): void;
  finish(): DownloadHashResult;
  abort(): void;
}

export interface TransferFileStore {
  stat(path: string): Promise<LocalFileStat | undefined>;
  readChunk(path: string, offset: number, length: number): Promise<ArrayBuffer>;
  hashFile(path: string): Promise<string>;
  openDownloadWriter(tempPath: string, append: boolean): DownloadWriter;
  commitDownload(tempPath: string, finalPath: string): Promise<void>;
  deleteFile(path: string): Promise<void>;
}

export interface ConflictRequest {
  taskId: string;
  direction: string;
  fileName: string;
  existingSize: number;
  existingDate: string;
  newSize: number;
  targetPath: string;
  batchRemaining: number;
}

export type ConflictResolver = (request: ConflictRequest) => Promise<ConflictDecision>;

export interface NewTransferInput {
  direction: string;
  deviceId: string;
  deviceName: string;
  root: string;
  dir: string;
  remotePath: string;
  fileName: string;
  localPath: string;
  batchId: string;
}

export type TransferListener = () => void;

const INTERNAL_DOWNLOAD_RESET: string = 'downloadReset';
const INTERNAL_CANCELED: string = 'canceled';

function defaultDelay(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}

function rethrowTransferError(error: Object): never {
  if (error instanceof Error) {
    throw error;
  }
  throw new Error('Transfer operation failed');
}

function dateOnly(ms: number): string {
  if (ms <= 0 || ms !== ms) {
    return '';
  }
  const date: Date = new Date(ms);
  const month: number = date.getMonth() + 1;
  const day: number = date.getDate();
  return date.getFullYear().toString() + '-' + (month < 10 ? '0' : '') + month.toString() + '-'
    + (day < 10 ? '0' : '') + day.toString();
}

function siblingPath(localPath: string, newName: string): string {
  const slash: number = localPath.lastIndexOf('/');
  if (slash < 0) {
    return newName;
  }
  return localPath.substring(0, slash + 1) + newName;
}

/**
 * Serial (concurrency 1) transfer queue + state machine + persistence.
 * Pure orchestration: all network, file and storage access is injected so the
 * whole engine runs in host unit tests (PRD §6, protocol §7.8).
 */
export class TransferService {
  private readonly gateway: TransferGateway;
  private readonly fileStore: TransferFileStore;
  private readonly persistence: TransferPersistence;
  private readonly authProvider: TransferAuthProvider;
  private readonly nowFn: () => number;
  private readonly delayFn: (ms: number) => Promise<void>;
  private conflictResolver: ConflictResolver | undefined = undefined;
  private tasks: TransferTask[] = [];
  private listeners: TransferListener[] = [];
  private running: boolean = false;
  private activeTaskId: string = '';
  private activeCancel: CancelFlag | undefined = undefined;
  private userCancelledTaskId: string = '';
  private idleWaiters: Array<() => void> = [];
  private batchPolicies: Map<string, string> = new Map<string, string>();
  private sequence: number = 0;
  private lastPersistMs: number = 0;

  constructor(gateway: TransferGateway, fileStore: TransferFileStore, persistence: TransferPersistence,
    authProvider: TransferAuthProvider, nowFn?: () => number, delayFn?: (ms: number) => Promise<void>) {
    this.gateway = gateway;
    this.fileStore = fileStore;
    this.persistence = persistence;
    this.authProvider = authProvider;
    this.nowFn = nowFn === undefined ? (): number => Date.now() : nowFn;
    this.delayFn = delayFn === undefined ? defaultDelay : delayFn;
  }

  setConflictResolver(resolver: ConflictResolver | undefined): void {
    this.conflictResolver = resolver;
  }

  addListener(listener: TransferListener): void {
    this.listeners.push(listener);
  }

  removeListener(listener: TransferListener): void {
    const next: TransferListener[] = [];
    let index: number = 0;
    while (index < this.listeners.length) {
      if (this.listeners[index] !== listener) {
        next.push(this.listeners[index]);
      }
      index += 1;
    }
    this.listeners = next;
  }

  private emit(): void {
    const snapshot: TransferListener[] = this.listeners.slice();
    let index: number = 0;
    while (index < snapshot.length) {
      try {
        snapshot[index]();
      } catch (error) {
        // a listener failure must not break the queue
      }
      index += 1;
    }
  }

  list(): TransferTask[] {
    return cloneTasks(this.tasks);
  }

  getTask(id: string): TransferTask | undefined {
    const found: TransferTask | undefined = this.findTask(id);
    return found === undefined ? undefined : cloneTask(found);
  }

  activeCount(): number {
    let count: number = 0;
    let index: number = 0;
    while (index < this.tasks.length) {
      if (isActiveStatus(this.tasks[index].status)) {
        count += 1;
      }
      index += 1;
    }
    return count;
  }

  private findTask(id: string): TransferTask | undefined {
    let index: number = 0;
    while (index < this.tasks.length) {
      if (this.tasks[index].id === id) {
        return this.tasks[index];
      }
      index += 1;
    }
    return undefined;
  }

  private queuedTasks(): TransferTask[] {
    const queued: TransferTask[] = [];
    let index: number = 0;
    while (index < this.tasks.length) {
      if (this.tasks[index].status === STATUS_QUEUED) {
        queued.push(this.tasks[index]);
      }
      index += 1;
    }
    return queued;
  }

  private async persistNow(): Promise<void> {
    const snapshot: TransferTask[] = pruneTasks(this.tasks);
    try {
      await this.persistence.write(snapshot);
    } catch (error) {
      // persistence is best-effort; in-memory queue continues
    }
    this.lastPersistMs = this.nowFn();
  }

  private async persistThrottled(): Promise<void> {
    if (this.nowFn() - this.lastPersistMs >= 1000) {
      await this.persistNow();
    }
  }

  private async updateAndPersist(task: TransferTask): Promise<void> {
    task.updatedAt = this.nowFn();
    this.emit();
    await this.persistNow();
  }

  /** Reads persisted tasks and applies the PRD §6.6 restart boundary. */
  async load(): Promise<TransferTask[]> {
    let stored: TransferTask[] = [];
    try {
      stored = await this.persistence.read();
    } catch (error) {
      stored = [];
    }
    let hadActive: boolean = false;
    let index: number = 0;
    while (index < stored.length) {
      if (isActiveStatus(stored[index].status)) {
        hadActive = true;
        break;
      }
      index += 1;
    }
    this.tasks = applyRestartRecovery(stored, this.nowFn());
    this.emit();
    if (hadActive) {
      await this.persistNow();
    }
    return this.list();
  }

  async enqueue(input: NewTransferInput): Promise<TransferTask> {
    const nowMs: number = this.nowFn();
    this.sequence += 1;
    const id: string = 'task_' + nowMs.toString() + '_' + this.sequence.toString();
    const batchId: string = input.batchId.length > 0 ? input.batchId
      : 'batch_' + nowMs.toString() + '_' + this.sequence.toString();
    const task: TransferTask = {
      id: id,
      batchId: batchId,
      remoteTransferId: '',
      direction: input.direction,
      deviceId: input.deviceId,
      deviceName: input.deviceName,
      root: input.root,
      dir: input.dir.length > 0 ? input.dir : DEFAULT_UPLOAD_DIR,
      remotePath: input.remotePath,
      fileName: input.fileName,
      localPath: input.localPath,
      sizeBytes: 0,
      transferredBytes: 0,
      chunkSize: DEFAULT_CHUNK_SIZE,
      status: STATUS_QUEUED,
      errorCategory: CATEGORY_NONE,
      conflictPolicy: POLICY_ASK,
      sha256: '',
      verified: false,
      createdAt: nowMs,
      updatedAt: nowMs,
      completedAt: 0
    };
    this.tasks.push(task);
    await this.persistNow();
    this.emit();
    this.pump();
    return cloneTask(task);
  }

  async cancelTask(id: string): Promise<void> {
    const task: TransferTask | undefined = this.findTask(id);
    if (task === undefined || !isActiveStatus(task.status)) {
      return;
    }
    if (this.running && this.activeTaskId === id) {
      this.userCancelledTaskId = id;
      if (this.activeCancel !== undefined) {
        this.activeCancel.cancel();
      }
    }
    const nowMs: number = this.nowFn();
    task.status = STATUS_CANCELED;
    task.errorCategory = CATEGORY_NONE;
    task.completedAt = nowMs;
    task.updatedAt = nowMs;
    await this.persistNow();
    this.emit();
    if (!this.running || this.activeTaskId !== id) {
      this.notifyIdle();
    }
  }

  async retryTask(id: string): Promise<boolean> {
    const task: TransferTask | undefined = this.findTask(id);
    if (task === undefined) {
      return false;
    }
    if (task.status !== STATUS_FAILED && task.status !== STATUS_CANCELED) {
      return false;
    }
    if (task.errorCategory === CATEGORY_SKIPPED) {
      return false;
    }
    task.status = STATUS_QUEUED;
    task.errorCategory = CATEGORY_NONE;
    task.verified = false;
    task.completedAt = 0;
    task.updatedAt = this.nowFn();
    await this.persistNow();
    this.emit();
    this.pump();
    return true;
  }

  async removeTask(id: string): Promise<boolean> {
    const task: TransferTask | undefined = this.findTask(id);
    if (task === undefined || isActiveStatus(task.status)) {
      return false;
    }
    const next: TransferTask[] = [];
    let index: number = 0;
    while (index < this.tasks.length) {
      if (this.tasks[index].id !== id) {
        next.push(this.tasks[index]);
      }
      index += 1;
    }
    this.tasks = next;
    await this.persistNow();
    this.emit();
    return true;
  }

  whenIdle(): Promise<void> {
    if (!this.running && this.queuedTasks().length === 0) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void) => {
      this.idleWaiters.push(resolve);
    });
  }

  private notifyIdle(): void {
    if (!this.running && this.queuedTasks().length === 0) {
      const waiters: Array<() => void> = this.idleWaiters;
      this.idleWaiters = [];
      let index: number = 0;
      while (index < waiters.length) {
        waiters[index]();
        index += 1;
      }
    }
  }

  private pump(): void {
    if (this.running) {
      return;
    }
    const queued: TransferTask[] = this.queuedTasks();
    if (queued.length === 0) {
      this.notifyIdle();
      return;
    }
    const next: TransferTask = queued[0];
    this.running = true;
    this.activeTaskId = next.id;
    this.userCancelledTaskId = '';
    const cancel: CancelFlag = new CancelFlag();
    this.activeCancel = cancel;
    this.runLoop(next.id, cancel);
  }

  private async runLoop(taskId: string, cancel: CancelFlag): Promise<void> {
    try {
      await this.executeTask(taskId, cancel);
    } catch (error) {
      const cls = classifyTransferError(error as Object);
      const task: TransferTask | undefined = this.findTask(taskId);
      if (task !== undefined) {
        await this.markFailed(task, cls.category);
      }
    } finally {
      if (this.activeCancel === cancel) {
        this.activeCancel = undefined;
        this.activeTaskId = '';
      }
      this.running = false;
      this.userCancelledTaskId = '';
      await this.persistNow();
      this.emit();
      this.pump();
    }
  }

  private async executeTask(taskId: string, cancel: CancelFlag): Promise<void> {
    const task: TransferTask | undefined = this.findTask(taskId);
    if (task === undefined) {
      return;
    }
    let auth: TransferAuthContext | undefined = undefined;
    try {
      auth = await this.authProvider.resolve(task.deviceId);
    } catch (error) {
      auth = undefined;
    }
    if (auth === undefined || auth.token.length === 0 || auth.caPath.length === 0 || auth.host.length === 0) {
      await this.markFailed(task, CATEGORY_UNAUTHORIZED);
      return;
    }
    const isUpload: boolean = task.direction === DIRECTION_UPLOAD;
    let autoRetries: number = 0;
    while (true) {
      try {
        if (isUpload) {
          await this.runUpload(task, auth, cancel);
        } else {
          await this.runDownload(task, auth, cancel);
        }
        return;
      } catch (error) {
        if (this.userCancelledTaskId === task.id) {
          await this.finishCanceled(task, auth);
          return;
        }
        if (error instanceof TransferFailure) {
          const failure: TransferFailure = error as TransferFailure;
          if (failure.category === INTERNAL_DOWNLOAD_RESET) {
            await this.safeDelete(task.localPath + '.part');
            task.transferredBytes = 0;
            continue;
          }
          if (failure.category === INTERNAL_CANCELED) {
            await this.finishCanceled(task, auth);
            return;
          }
        }
        const cls = classifyTransferError(error as Object);
        if (cls.autoRetry && autoRetries < MAX_AUTO_RETRIES) {
          autoRetries += 1;
          await this.delayFn(autoRetries === 1 ? 2000 : 4000);
          if (this.userCancelledTaskId === task.id) {
            await this.finishCanceled(task, auth);
            return;
          }
          continue;
        }
        await this.markFailed(task, cls.category);
        return;
      }
    }
  }

  private async markFailed(task: TransferTask, category: string): Promise<void> {
    const nowMs: number = this.nowFn();
    task.status = STATUS_FAILED;
    task.errorCategory = category;
    task.verified = false;
    task.updatedAt = nowMs;
    await this.persistNow();
    this.emit();
  }

  private async markSkipped(task: TransferTask): Promise<void> {
    const nowMs: number = this.nowFn();
    task.status = STATUS_CANCELED;
    task.errorCategory = CATEGORY_SKIPPED;
    task.completedAt = nowMs;
    task.updatedAt = nowMs;
    await this.persistNow();
    this.emit();
  }

  private async finishCanceled(task: TransferTask, auth: TransferAuthContext): Promise<void> {
    const nowMs: number = this.nowFn();
    if (task.status !== STATUS_CANCELED) {
      task.status = STATUS_CANCELED;
      task.errorCategory = CATEGORY_NONE;
      task.completedAt = nowMs;
    }
    task.updatedAt = nowMs;
    await this.tryCancelRemote(task, auth);
    await this.persistNow();
    this.emit();
  }

  private async tryCancelRemote(task: TransferTask, auth: TransferAuthContext): Promise<void> {
    if (task.remoteTransferId.length === 0) {
      return;
    }
    const remoteId: string = task.remoteTransferId;
    try {
      await this.gateway.cancelTransfer(auth.host, auth.port, auth.caPath, auth.token, remoteId);
    } catch (error) {
      // best-effort release; server may have already dropped the task
    }
    task.remoteTransferId = '';
  }

  private async safeDelete(path: string): Promise<void> {
    try {
      await this.fileStore.deleteFile(path);
    } catch (error) {
      // best-effort cleanup
    }
  }

  private async decideConflict(task: TransferTask, existingSize: number, existingDate: string, newSize: number,
    targetPath: string): Promise<ConflictDecision> {
    const preset: string | undefined = this.batchPolicies.get(task.batchId);
    if (preset !== undefined && preset.length > 0) {
      const decision: ConflictDecision = { policy: preset, applyToRest: false };
      return decision;
    }
    const resolver: ConflictResolver | undefined = this.conflictResolver;
    if (resolver === undefined) {
      const fallback: ConflictDecision = { policy: POLICY_SKIP, applyToRest: false };
      return fallback;
    }
    let remaining: number = 0;
    let index: number = 0;
    while (index < this.tasks.length) {
      if (this.tasks[index].batchId === task.batchId && this.tasks[index].status === STATUS_QUEUED) {
        remaining += 1;
      }
      index += 1;
    }
    const request: ConflictRequest = {
      taskId: task.id,
      direction: task.direction,
      fileName: task.fileName,
      existingSize: existingSize,
      existingDate: existingDate,
      newSize: newSize,
      targetPath: targetPath,
      batchRemaining: remaining
    };
    const decision: ConflictDecision = await resolver(request);
    if (decision.applyToRest && (decision.policy === POLICY_KEEP_BOTH || decision.policy === POLICY_OVERWRITE
      || decision.policy === POLICY_SKIP)) {
      this.batchPolicies.set(task.batchId, decision.policy);
    }
    return decision;
  }

  private async cancelBatch(task: TransferTask): Promise<void> {
    const nowMs: number = this.nowFn();
    const batchId: string = task.batchId;
    let index: number = 0;
    while (index < this.tasks.length) {
      const item: TransferTask = this.tasks[index];
      if (item.batchId === batchId && (item.id === task.id || item.status === STATUS_QUEUED)) {
        if (isActiveStatus(item.status)) {
          item.status = STATUS_CANCELED;
          item.errorCategory = CATEGORY_NONE;
          item.completedAt = nowMs;
          item.updatedAt = nowMs;
        }
      }
      index += 1;
    }
    await this.persistNow();
    this.emit();
  }

  private async runUpload(task: TransferTask, auth: TransferAuthContext, cancel: CancelFlag): Promise<void> {
    if (task.status === STATUS_QUEUED || task.status === STATUS_FAILED || task.status === STATUS_CANCELED) {
      task.status = STATUS_PREPARING;
      task.errorCategory = CATEGORY_NONE;
      task.verified = false;
      task.completedAt = 0;
      await this.updateAndPersist(task);
    }
    if (task.sha256.length === 0) {
      let localStat: LocalFileStat | undefined = undefined;
      try {
        localStat = await this.fileStore.stat(task.localPath);
      } catch (error) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'stat local file failed');
      }
      if (localStat === undefined) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'local file missing');
      }
      let hash: string = '';
      try {
        hash = await this.fileStore.hashFile(task.localPath);
      } catch (error) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'hash local file failed');
      }
      if (hash.length !== 64) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'invalid local hash');
      }
      task.sizeBytes = localStat.size;
      task.sha256 = hash;
      task.transferredBytes = 0;
      await this.updateAndPersist(task);
    }
    if (task.remoteTransferId.length === 0) {
      await this.createUploadWithConflict(task, auth);
      if (task.status === STATUS_CANCELED) {
        return;
      }
    } else {
      let needCreate: boolean = false;
      try {
        const state = await this.gateway.getTransfer(auth.host, auth.port, auth.caPath, auth.token, task.remoteTransferId);
        if (state.status === STATUS_COMPLETED) {
          task.status = STATUS_COMPLETED;
          task.verified = true;
          task.transferredBytes = state.size;
          task.sizeBytes = state.size;
          task.completedAt = this.nowFn();
          if (state.remotePath.length > 0) {
            task.remotePath = state.remotePath;
          }
          await this.updateAndPersist(task);
          return;
        }
        if (state.status === STATUS_FAILED || state.status === STATUS_CANCELED) {
          task.remoteTransferId = '';
          task.transferredBytes = 0;
          needCreate = true;
        } else {
          task.transferredBytes = state.receivedBytes;
        }
      } catch (error) {
        if (error instanceof BridgeError && (error as BridgeError).code === 'transfer_not_found') {
          task.remoteTransferId = '';
          task.transferredBytes = 0;
          needCreate = true;
        } else {
          rethrowTransferError(error as Object);
        }
      }
      if (needCreate) {
        await this.createUploadWithConflict(task, auth);
        if (task.status === STATUS_CANCELED) {
          return;
        }
      }
    }
    task.status = STATUS_TRANSFERRING;
    task.errorCategory = CATEGORY_NONE;
    await this.updateAndPersist(task);
    const chunkSize: number = task.chunkSize > 0 ? task.chunkSize : DEFAULT_CHUNK_SIZE;
    while (task.transferredBytes < task.sizeBytes) {
      if (cancel.isCancelled() || this.userCancelledTaskId === task.id) {
        throw new TransferFailure(INTERNAL_CANCELED, 'canceled');
      }
      const remaining: number = task.sizeBytes - task.transferredBytes;
      const length: number = remaining < chunkSize ? remaining : chunkSize;
      let data: ArrayBuffer;
      try {
        data = await this.fileStore.readChunk(task.localPath, task.transferredBytes, length);
      } catch (error) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'read local chunk failed');
      }
      if (data === undefined || data === null || data.byteLength === 0) {
        throw new TransferFailure(CATEGORY_LOCAL_READ, 'empty local chunk');
      }
      try {
        const chunkResult = await this.gateway.putChunk(auth.host, auth.port, auth.caPath, auth.token,
          task.remoteTransferId, task.transferredBytes, data);
        task.transferredBytes = chunkResult.nextOffset;
      } catch (error) {
        if (error instanceof BridgeError && (error as BridgeError).code === 'offset_mismatch') {
          const bridgeError: BridgeError = error as BridgeError;
          task.transferredBytes = bridgeError.expectedOffset >= 0 ? bridgeError.expectedOffset : 0;
          await this.updateAndPersist(task);
          continue;
        }
        rethrowTransferError(error as Object);
      }
      task.updatedAt = this.nowFn();
      this.emit();
      await this.persistThrottled();
    }
    if (cancel.isCancelled() || this.userCancelledTaskId === task.id) {
      throw new TransferFailure(INTERNAL_CANCELED, 'canceled');
    }
    task.status = STATUS_VERIFYING;
    await this.updateAndPersist(task);
    let completed: TransferCompleteResult;
    try {
      completed = await this.gateway.completeTransfer(auth.host, auth.port, auth.caPath, auth.token,
        task.remoteTransferId, task.sha256);
    } catch (error) {
      if (error instanceof BridgeError && (error as BridgeError).code === 'checksum_mismatch') {
        await this.tryCancelRemote(task, auth);
        task.transferredBytes = 0;
      }
      rethrowTransferError(error as Object);
    }
    if (!completed.verified) {
      await this.tryCancelRemote(task, auth);
      task.transferredBytes = 0;
      throw new TransferFailure(CATEGORY_CHECKSUM, 'server checksum mismatch');
    }
    task.status = STATUS_COMPLETED;
    task.verified = true;
    if (completed.remotePath.length > 0) {
      task.remotePath = completed.remotePath;
    }
    if (completed.size > 0) {
      task.sizeBytes = completed.size;
    }
    task.transferredBytes = task.sizeBytes;
    task.completedAt = this.nowFn();
    await this.updateAndPersist(task);
  }

  private async createUploadWithConflict(task: TransferTask, auth: TransferAuthContext): Promise<void> {
    while (true) {
      let effectivePolicy: string = task.conflictPolicy;
      if (effectivePolicy === POLICY_ASK) {
        const preset: string | undefined = this.batchPolicies.get(task.batchId);
        if (preset !== undefined && preset.length > 0) {
          effectivePolicy = preset;
        }
      }
      const input: UploadCreateInput = {
        root: task.root,
        dir: task.dir,
        name: task.fileName,
        size: task.sizeBytes,
        sha256: task.sha256,
        chunkSize: task.chunkSize,
        conflictPolicy: effectivePolicy === POLICY_ASK ? '' : effectivePolicy
      };
      try {
        const created = await this.gateway.createUpload(auth.host, auth.port, auth.caPath, auth.token, input);
        task.remoteTransferId = created.transferId;
        task.remotePath = created.remotePath;
        task.sizeBytes = created.totalBytes;
        task.transferredBytes = created.receivedBytes;
        if (created.chunkSize > 0) {
          task.chunkSize = created.chunkSize;
        }
        await this.updateAndPersist(task);
        return;
      } catch (error) {
        if (error instanceof BridgeError && (error as BridgeError).code === 'conflict') {
          const bridgeError: BridgeError = error as BridgeError;
          const existingDate: string = bridgeError.existingModifiedAt.length >= 10
            ? bridgeError.existingModifiedAt.substring(0, 10) : '';
          const targetPath: string = task.dir + '/' + task.fileName;
          const decision: ConflictDecision = await this.decideConflict(task,
            bridgeError.existingSize >= 0 ? bridgeError.existingSize : 0, existingDate, task.sizeBytes, targetPath);
          if (decision.policy === POLICY_SKIP) {
            await this.markSkipped(task);
            return;
          }
          if (decision.policy === POLICY_CANCEL_BATCH) {
            await this.cancelBatch(task);
            return;
          }
          task.conflictPolicy = decision.policy;
          await this.updateAndPersist(task);
          continue;
        }
        rethrowTransferError(error as Object);
      }
    }
  }

  private async resolveDownloadTarget(task: TransferTask, auth: TransferAuthContext): Promise<void> {
    let existing: LocalFileStat | undefined = undefined;
    try {
      existing = await this.fileStore.stat(task.localPath);
    } catch (error) {
      existing = undefined;
    }
    if (existing === undefined) {
      return;
    }
    if (task.conflictPolicy === POLICY_ASK) {
      const decision: ConflictDecision = await this.decideConflict(task, existing.size,
        dateOnly(existing.modifiedAtMs), task.sizeBytes, task.remotePath.length > 0 ? task.remotePath : task.fileName);
      if (decision.policy === POLICY_SKIP) {
        await this.tryCancelRemote(task, auth);
        await this.markSkipped(task);
        return;
      }
      if (decision.policy === POLICY_CANCEL_BATCH) {
        await this.tryCancelRemote(task, auth);
        await this.cancelBatch(task);
        return;
      }
      task.conflictPolicy = decision.policy;
      await this.updateAndPersist(task);
    }
    if (task.conflictPolicy === POLICY_KEEP_BOTH) {
      let index: number = 1;
      let candidateName: string = keepBothName(task.fileName, index);
      let candidatePath: string = siblingPath(task.localPath, candidateName);
      let candidateExists: boolean = true;
      while (candidateExists && index < 1000) {
        let stat: LocalFileStat | undefined = undefined;
        try {
          stat = await this.fileStore.stat(candidatePath);
        } catch (error) {
          stat = undefined;
        }
        candidateExists = stat !== undefined;
        if (!candidateExists) {
          break;
        }
        index += 1;
        candidateName = keepBothName(task.fileName, index);
        candidatePath = siblingPath(task.localPath, candidateName);
      }
      task.fileName = candidateName;
      task.localPath = candidatePath;
      await this.updateAndPersist(task);
    }
  }

  private async runDownload(task: TransferTask, auth: TransferAuthContext, cancel: CancelFlag): Promise<void> {
    if (task.status === STATUS_QUEUED || task.status === STATUS_FAILED || task.status === STATUS_CANCELED) {
      task.status = STATUS_PREPARING;
      task.errorCategory = CATEGORY_NONE;
      task.verified = false;
      task.completedAt = 0;
      await this.updateAndPersist(task);
    }
    if (task.remoteTransferId.length === 0) {
      const created = await this.gateway.createDownload(auth.host, auth.port, auth.caPath, auth.token,
        { root: task.root, path: task.remotePath });
      task.remoteTransferId = created.transferId;
      task.sizeBytes = created.size;
      task.sha256 = created.sha256;
      task.transferredBytes = 0;
      await this.updateAndPersist(task);
    }
    // Fast path: local file already committed but complete confirmation failed on a previous attempt.
    if (task.status === STATUS_VERIFYING && task.sha256.length === 64) {
      let existing: LocalFileStat | undefined = undefined;
      try {
        existing = await this.fileStore.stat(task.localPath);
      } catch (error) {
        existing = undefined;
      }
      if (existing !== undefined && existing.size === task.sizeBytes) {
        let localHash: string = '';
        try {
          localHash = await this.fileStore.hashFile(task.localPath);
        } catch (error) {
          localHash = '';
        }
        if (localHash === task.sha256) {
          await this.confirmDownloadComplete(task, auth, localHash);
          return;
        }
      }
    }
    await this.resolveDownloadTarget(task, auth);
    if (task.status === STATUS_CANCELED) {
      return;
    }
    const tempPath: string = task.localPath + '.part';
    let offset: number = 0;
    let partStat: LocalFileStat | undefined = undefined;
    try {
      partStat = await this.fileStore.stat(tempPath);
    } catch (error) {
      partStat = undefined;
    }
    if (partStat !== undefined && partStat.size > 0 && partStat.size < task.sizeBytes) {
      offset = partStat.size;
    } else if (partStat !== undefined) {
      await this.safeDelete(tempPath);
      offset = 0;
    }
    task.status = STATUS_TRANSFERRING;
    await this.updateAndPersist(task);
    let writer: DownloadWriter | undefined = undefined;
    try {
      writer = this.fileStore.openDownloadWriter(tempPath, offset > 0);
    } catch (error) {
      throw new TransferFailure(CATEGORY_STORAGE, 'cannot open download temp');
    }
    let overflow: boolean = false;
    let writeFailed: boolean = false;
    let received: number = offset;
    const onChunk: DownloadChunkHandler = (chunk: ArrayBuffer): void => {
      if (writer === undefined || overflow || writeFailed) {
        return;
      }
      try {
        writer.write(chunk);
        received += chunk.byteLength;
        task.transferredBytes = received;
        task.updatedAt = this.nowFn();
        this.emit();
        if (received > task.sizeBytes) {
          overflow = true;
          cancel.cancel();
        }
      } catch (error) {
        writeFailed = true;
        cancel.cancel();
      }
    };
    try {
      await this.gateway.streamDownload(auth.host, auth.port, auth.caPath, auth.token, task.remoteTransferId,
        offset, cancel, onChunk);
    } catch (error) {
      if (writer !== undefined) {
        writer.abort();
        writer = undefined;
      }
      if (overflow) {
        throw new TransferFailure(INTERNAL_DOWNLOAD_RESET, 'range fallback overrun');
      }
      if (writeFailed) {
        await this.safeDelete(tempPath);
        throw new TransferFailure(CATEGORY_STORAGE, 'write download temp failed');
      }
      if (this.userCancelledTaskId === task.id || cancel.isCancelled()) {
        throw new TransferFailure(INTERNAL_CANCELED, 'canceled');
      }
      if (error instanceof BridgeError && (error as BridgeError).code === 'transfer_not_found') {
        task.remoteTransferId = '';
        task.transferredBytes = 0;
      }
      rethrowTransferError(error as Object);
    }
    if (writer === undefined) {
      throw new TransferFailure(CATEGORY_STORAGE, 'download writer missing');
    }
    let finishResult: DownloadHashResult;
    try {
      finishResult = writer.finish();
    } catch (error) {
      writer.abort();
      await this.safeDelete(tempPath);
      throw new TransferFailure(CATEGORY_STORAGE, 'finalize download failed');
    }
    writer = undefined;
    if (finishResult.size !== task.sizeBytes || finishResult.sha256 !== task.sha256) {
      await this.safeDelete(tempPath);
      task.transferredBytes = 0;
      throw new TransferFailure(CATEGORY_CHECKSUM, 'local checksum mismatch');
    }
    task.transferredBytes = finishResult.size;
    task.status = STATUS_VERIFYING;
    await this.updateAndPersist(task);
    try {
      await this.fileStore.commitDownload(tempPath, task.localPath);
    } catch (error) {
      await this.safeDelete(tempPath);
      throw new TransferFailure(CATEGORY_STORAGE, 'commit download failed');
    }
    await this.confirmDownloadComplete(task, auth, finishResult.sha256);
  }

  private async confirmDownloadComplete(task: TransferTask, auth: TransferAuthContext, sha256: string): Promise<void> {
    task.status = STATUS_VERIFYING;
    await this.updateAndPersist(task);
    let completed: TransferCompleteResult;
    try {
      completed = await this.gateway.completeTransfer(auth.host, auth.port, auth.caPath, auth.token,
        task.remoteTransferId, sha256);
    } catch (error) {
      if (error instanceof BridgeError && (error as BridgeError).code === 'checksum_mismatch') {
        await this.tryCancelRemote(task, auth);
        task.transferredBytes = 0;
      }
      rethrowTransferError(error as Object);
    }
    if (!completed.verified) {
      await this.tryCancelRemote(task, auth);
      task.transferredBytes = 0;
      throw new TransferFailure(CATEGORY_CHECKSUM, 'server checksum mismatch');
    }
    task.status = STATUS_COMPLETED;
    task.verified = true;
    task.transferredBytes = task.sizeBytes;
    task.completedAt = this.nowFn();
    await this.updateAndPersist(task);
  }
}
