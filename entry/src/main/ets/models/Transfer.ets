export const DIRECTION_UPLOAD: string = 'upload';
export const DIRECTION_DOWNLOAD: string = 'download';

export const STATUS_QUEUED: string = 'queued';
export const STATUS_PREPARING: string = 'preparing';
export const STATUS_TRANSFERRING: string = 'transferring';
export const STATUS_VERIFYING: string = 'verifying';
export const STATUS_COMPLETED: string = 'completed';
export const STATUS_FAILED: string = 'failed';
export const STATUS_CANCELED: string = 'canceled';

export const POLICY_ASK: string = 'ask';
export const POLICY_KEEP_BOTH: string = 'keepBoth';
export const POLICY_OVERWRITE: string = 'overwrite';
export const POLICY_SKIP: string = 'skip';
export const POLICY_CANCEL_BATCH: string = 'cancelBatch';

export const CATEGORY_NONE: string = '';
export const CATEGORY_NETWORK: string = 'network';
export const CATEGORY_TIMEOUT: string = 'timeout';
export const CATEGORY_UNAUTHORIZED: string = 'unauthorized';
export const CATEGORY_FORBIDDEN: string = 'forbidden';
export const CATEGORY_NOT_FOUND: string = 'notFound';
export const CATEGORY_STORAGE: string = 'storage';
export const CATEGORY_CHECKSUM: string = 'checksum';
export const CATEGORY_LOCAL_READ: string = 'localRead';
export const CATEGORY_SERVER: string = 'server';
export const CATEGORY_PROTOCOL: string = 'protocol';
export const CATEGORY_RESTART: string = 'restart';
export const CATEGORY_SKIPPED: string = 'skipped';

export const DEFAULT_CHUNK_SIZE: number = 524288;
export const MAX_TASK_RECORDS: number = 100;
export const MAX_AUTO_RETRIES: number = 2;
export const DEFAULT_UPLOAD_DIR: string = 'Downloads';

export interface TransferTask {
  id: string;
  batchId: string;
  remoteTransferId: string;
  direction: string;
  deviceId: string;
  deviceName: string;
  root: string;
  dir: string;
  remotePath: string;
  fileName: string;
  localPath: string;
  sizeBytes: number;
  transferredBytes: number;
  chunkSize: number;
  status: string;
  errorCategory: string;
  conflictPolicy: string;
  sha256: string;
  verified: boolean;
  createdAt: number;
  updatedAt: number;
  completedAt: number;
}

export interface ConflictDecision {
  policy: string;
  applyToRest: boolean;
}

export function isActiveStatus(status: string): boolean {
  return status === STATUS_QUEUED || status === STATUS_PREPARING || status === STATUS_TRANSFERRING
    || status === STATUS_VERIFYING;
}

export function isTerminalStatus(status: string): boolean {
  return status === STATUS_COMPLETED || status === STATUS_FAILED || status === STATUS_CANCELED;
}

export function progressPercentOf(transferredBytes: number, totalBytes: number): number {
  if (totalBytes <= 0) {
    return 0;
  }
  const value: number = Math.floor((transferredBytes * 100) / totalBytes);
  if (value < 0) {
    return 0;
  }
  return value > 100 ? 100 : value;
}

/** "report.pdf" + 1 -> "report (1).pdf"; names without extension append the suffix. */
export function keepBothName(fileName: string, index: number): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot <= 0 || dot === fileName.length - 1) {
    return fileName + ' (' + index.toString() + ')';
  }
  const base: string = fileName.substring(0, dot);
  const ext: string = fileName.substring(dot);
  return base + ' (' + index.toString() + ')' + ext;
}

export function cloneTask(task: TransferTask): TransferTask {
  return {
    id: task.id,
    batchId: task.batchId,
    remoteTransferId: task.remoteTransferId,
    direction: task.direction,
    deviceId: task.deviceId,
    deviceName: task.deviceName,
    root: task.root,
    dir: task.dir,
    remotePath: task.remotePath,
    fileName: task.fileName,
    localPath: task.localPath,
    sizeBytes: task.sizeBytes,
    transferredBytes: task.transferredBytes,
    chunkSize: task.chunkSize,
    status: task.status,
    errorCategory: task.errorCategory,
    conflictPolicy: task.conflictPolicy,
    sha256: task.sha256,
    verified: task.verified,
    createdAt: task.createdAt,
    updatedAt: task.updatedAt,
    completedAt: task.completedAt
  };
}

export function cloneTasks(tasks: TransferTask[]): TransferTask[] {
  const copy: TransferTask[] = [];
  let index: number = 0;
  while (index < tasks.length) {
    copy.push(cloneTask(tasks[index]));
    index += 1;
  }
  return copy;
}

/**
 * Restart boundary (PRD §6.6): completed/canceled records survive untouched;
 * any unfinished task becomes failed with the "restart interrupted" category.
 */
export function applyRestartRecovery(tasks: TransferTask[], nowMs: number): TransferTask[] {
  const next: TransferTask[] = [];
  let index: number = 0;
  while (index < tasks.length) {
    const task: TransferTask = cloneTask(tasks[index]);
    if (isActiveStatus(task.status)) {
      task.status = STATUS_FAILED;
      task.errorCategory = CATEGORY_RESTART;
      task.updatedAt = nowMs;
    }
    next.push(task);
    index += 1;
  }
  return next;
}

/**
 * Keeps at most MAX_TASK_RECORDS entries; when over the cap the oldest
 * non-active record (smallest completed/updated time) is evicted first.
 */
export function pruneTasks(tasks: TransferTask[]): TransferTask[] {
  const next: TransferTask[] = cloneTasks(tasks);
  while (next.length > MAX_TASK_RECORDS) {
    let victimIndex: number = -1;
    let victimTime: number = 0;
    let fallbackIndex: number = 0;
    let fallbackTime: number = 0;
    let index: number = 0;
    while (index < next.length) {
      const task: TransferTask = next[index];
      const stamp: number = task.completedAt > 0 ? task.completedAt : task.updatedAt;
      if (index === 0 || stamp < fallbackTime) {
        fallbackIndex = index;
        fallbackTime = stamp;
      }
      if (!isActiveStatus(task.status)) {
        if (victimIndex < 0 || stamp < victimTime) {
          victimIndex = index;
          victimTime = stamp;
        }
      }
      index += 1;
    }
    next.splice(victimIndex >= 0 ? victimIndex : fallbackIndex, 1);
  }
  return next;
}

export function createEmptyTask(): TransferTask {
  return {
    id: '',
    batchId: '',
    remoteTransferId: '',
    direction: DIRECTION_UPLOAD,
    deviceId: '',
    deviceName: '',
    root: '',
    dir: DEFAULT_UPLOAD_DIR,
    remotePath: '',
    fileName: '',
    localPath: '',
    sizeBytes: 0,
    transferredBytes: 0,
    chunkSize: DEFAULT_CHUNK_SIZE,
    status: STATUS_QUEUED,
    errorCategory: CATEGORY_NONE,
    conflictPolicy: POLICY_ASK,
    sha256: '',
    verified: false,
    createdAt: 0,
    updatedAt: 0,
    completedAt: 0
  };
}
