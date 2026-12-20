import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import {
  createEmptyTask,
  TransferTask
} from '../models/Transfer';
import { TransferPersistence } from '../services/TransferService';

const STORE_NAME: string = 'bridge_transfers';
const KEY_TASKS: string = 'transfer_tasks_v1';

interface RawTransferTask {
  id?: string;
  batchId?: string;
  remoteTransferId?: string;
  direction?: string;
  deviceId?: string;
  deviceName?: string;
  root?: string;
  dir?: string;
  remotePath?: string;
  fileName?: string;
  localPath?: string;
  sizeBytes?: number;
  transferredBytes?: number;
  chunkSize?: number;
  status?: string;
  errorCategory?: string;
  conflictPolicy?: string;
  sha256?: string;
  verified?: boolean;
  createdAt?: number;
  updatedAt?: number;
  completedAt?: number;
}

function toTask(raw: RawTransferTask): TransferTask {
  const task: TransferTask = createEmptyTask();
  task.id = typeof raw.id === 'string' ? raw.id : '';
  task.batchId = typeof raw.batchId === 'string' ? raw.batchId : '';
  task.remoteTransferId = typeof raw.remoteTransferId === 'string' ? raw.remoteTransferId : '';
  task.direction = typeof raw.direction === 'string' ? raw.direction : 'upload';
  task.deviceId = typeof raw.deviceId === 'string' ? raw.deviceId : '';
  task.deviceName = typeof raw.deviceName === 'string' ? raw.deviceName : '';
  task.root = typeof raw.root === 'string' ? raw.root : '';
  task.dir = typeof raw.dir === 'string' ? raw.dir : 'Downloads';
  task.remotePath = typeof raw.remotePath === 'string' ? raw.remotePath : '';
  task.fileName = typeof raw.fileName === 'string' ? raw.fileName : '';
  task.localPath = typeof raw.localPath === 'string' ? raw.localPath : '';
  task.sizeBytes = typeof raw.sizeBytes === 'number' ? raw.sizeBytes : 0;
  task.transferredBytes = typeof raw.transferredBytes === 'number' ? raw.transferredBytes : 0;
  task.chunkSize = typeof raw.chunkSize === 'number' && raw.chunkSize > 0 ? raw.chunkSize : 524288;
  task.status = typeof raw.status === 'string' ? raw.status : 'queued';
  task.errorCategory = typeof raw.errorCategory === 'string' ? raw.errorCategory : '';
  task.conflictPolicy = typeof raw.conflictPolicy === 'string' ? raw.conflictPolicy : 'ask';
  task.sha256 = typeof raw.sha256 === 'string' ? raw.sha256 : '';
  task.verified = raw.verified === true;
  task.createdAt = typeof raw.createdAt === 'number' ? raw.createdAt : 0;
  task.updatedAt = typeof raw.updatedAt === 'number' ? raw.updatedAt : 0;
  task.completedAt = typeof raw.completedAt === 'number' ? raw.completedAt : 0;
  return task;
}

/** Persists transfer metadata under the single key transfer_tasks_v1 (never files or tokens). */
export class TransferPreferences implements TransferPersistence {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  private async getStore(): Promise<preferences.Preferences> {
    if (this.store !== undefined) {
      return this.store;
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
      this.store = store;
      return store;
    } catch (error) {
      throw new Error('Failed to open transfer preferences');
    }
  }

  async read(): Promise<TransferTask[]> {
    const store: preferences.Preferences = await this.getStore();
    const raw: preferences.ValueType = await store.get(KEY_TASKS, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return [];
    }
    try {
      const parsed: RawTransferTask[] = JSON.parse(raw) as RawTransferTask[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const tasks: TransferTask[] = [];
      let index: number = 0;
      while (index < parsed.length) {
        const item: RawTransferTask | null | undefined = parsed[index];
        if (item !== null && item !== undefined && typeof item.id === 'string' && item.id.length > 0) {
          tasks.push(toTask(item));
        }
        index += 1;
      }
      return tasks;
    } catch (error) {
      return [];
    }
  }

  async write(tasks: TransferTask[]): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    try {
      await store.put(KEY_TASKS, JSON.stringify(tasks));
      await store.flush();
    } catch (error) {
      throw new Error('Failed to save transfer preferences');
    }
  }
}
