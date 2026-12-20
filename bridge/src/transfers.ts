import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { BridgeError } from './errors.ts';
import { FileService, validateFileName, uniqueNameInDir } from './fs.ts';

export const MIN_CHUNK_BYTES = 65536;
export const DEFAULT_CHUNK_BYTES = 524288;
export const MAX_CHUNK_BYTES = 4194304;
export const MAX_ACTIVE_TRANSFERS = 4;

type TransferDirection = 'upload' | 'download';
type TransferStatus = 'transferring' | 'ready' | 'completed' | 'failed' | 'canceled';

interface TransferRecord {
  transferId: string;
  direction: TransferDirection;
  status: TransferStatus;
  rootId: string;
  relPath: string;
  dirRel?: string;
  dirReal?: string;
  finalName?: string;
  absPath?: string;
  partPath?: string;
  conflictPolicy?: 'keepBoth' | 'overwrite';
  size: number;
  sha256: string;
  chunkSize: number;
  receivedBytes: number;
  error: Record<string, unknown> | null;
  createdAt: string;
  updatedAt: string;
  completedAt: string | null;
}

function requireStringField(value: unknown, field: string): string {
  if (typeof value !== 'string' || value.length === 0) {
    throw new BridgeError(400, 'invalid_argument', field + ' is required');
  }
  return value;
}

function requireSha256(value: unknown, field: string): string {
  if (typeof value !== 'string' || !/^[0-9a-f]{64}$/.test(value)) {
    throw new BridgeError(400, 'invalid_argument', field + ' must be 64 lowercase hex characters');
  }
  return value;
}

export function sha256OfFile(absPath: string): string {
  const hash = crypto.createHash('sha256');
  const fd = fs.openSync(absPath, 'r');
  try {
    const buffer = Buffer.allocUnsafe(1024 * 1024);
    let position = 0;
    while (true) {
      const bytesRead = fs.readSync(fd, buffer, 0, buffer.length, position);
      if (bytesRead <= 0) {
        break;
      }
      hash.update(buffer.subarray(0, bytesRead));
      position += bytesRead;
    }
    return hash.digest('hex');
  } finally {
    fs.closeSync(fd);
  }
}

export class TransferService {
  private readonly fileService: FileService;
  private readonly transfers: Map<string, TransferRecord>;

  constructor(fileService: FileService) {
    this.fileService = fileService;
    this.transfers = new Map<string, TransferRecord>();
  }

  private activeCount(): number {
    let count = 0;
    const list = Array.from(this.transfers.values());
    for (const record of list) {
      if (record.status === 'transferring' || record.status === 'ready') {
        count += 1;
      }
    }
    return count;
  }

  private ensureCapacity(): void {
    if (this.activeCount() >= MAX_ACTIVE_TRANSFERS) {
      throw new BridgeError(429, 'transfer_limit_reached', 'Too many active transfers', true);
    }
  }

  private mustGet(id: string): TransferRecord {
    const record = this.transfers.get(id);
    if (record === undefined) {
      throw new BridgeError(404, 'transfer_not_found', 'Transfer not found');
    }
    return record;
  }

  private completedPayload(record: TransferRecord): Record<string, unknown> {
    return {
      transferId: record.transferId,
      status: 'completed',
      remotePath: record.relPath,
      size: record.size,
      sha256: record.sha256,
      verified: true,
      completedAt: record.completedAt
    };
  }

  create(body: Record<string, unknown>): Record<string, unknown> {
    if (body.direction === 'upload') {
      return this.createUpload(body);
    }
    if (body.direction === 'download') {
      return this.createDownload(body);
    }
    throw new BridgeError(400, 'invalid_argument', 'direction must be upload or download');
  }

  private createUpload(body: Record<string, unknown>): Record<string, unknown> {
    const rootId = requireStringField(body.root, 'root');
    const dirRaw = body.dir === undefined ? 'Downloads' : requireStringField(body.dir, 'dir');
    const name = validateFileName(body.name);
    if (typeof body.size !== 'number' || !Number.isInteger(body.size) || body.size < 0) {
      throw new BridgeError(400, 'invalid_argument', 'size must be a non-negative integer');
    }
    const size = body.size;
    const sha256 = requireSha256(body.sha256, 'sha256');
    let chunkSize = DEFAULT_CHUNK_BYTES;
    if (body.chunkSize !== undefined) {
      if (typeof body.chunkSize !== 'number' || !Number.isInteger(body.chunkSize)
        || body.chunkSize < MIN_CHUNK_BYTES || body.chunkSize > MAX_CHUNK_BYTES) {
        throw new BridgeError(400, 'invalid_argument', 'chunkSize must be an integer in 65536-4194304');
      }
      chunkSize = body.chunkSize;
    }
    let conflictPolicy: 'keepBoth' | 'overwrite' | undefined = undefined;
    if (body.conflictPolicy !== undefined) {
      if (body.conflictPolicy !== 'keepBoth' && body.conflictPolicy !== 'overwrite') {
        throw new BridgeError(400, 'invalid_argument', 'conflictPolicy must be keepBoth or overwrite');
      }
      conflictPolicy = body.conflictPolicy;
    }
    this.ensureCapacity();
    const createIfMissing = body.dir === undefined || dirRaw === 'Downloads';
    const resolvedDir = this.fileService.resolveUploadDirectory(rootId, dirRaw, createIfMissing);
    const dirReal = resolvedDir.absPath;
    let finalName = name;
    const targetAbs = path.join(dirReal, name);
    if (fs.existsSync(targetAbs)) {
      if (conflictPolicy === undefined) {
        const existingStat = fs.statSync(targetAbs);
        const existing = {
          name: name,
          size: existingStat.isFile() ? existingStat.size : 0,
          modifiedAt: new Date(existingStat.mtimeMs).toISOString()
        };
        throw new BridgeError(409, 'conflict', 'Target file already exists', false, { existing: existing });
      }
      if (conflictPolicy === 'keepBoth') {
        finalName = uniqueNameInDir(dirReal, name);
      }
    }
    const transferId = 'tr_' + crypto.randomBytes(8).toString('hex');
    const partPath = path.join(dirReal, '.' + finalName + '.' + transferId + '.part');
    try {
      fs.writeFileSync(partPath, Buffer.alloc(0));
    } catch (error) {
      throw new BridgeError(507, 'insufficient_storage', 'Unable to create temporary upload file', false);
    }
    const nowIso = new Date().toISOString();
    const relPath = dirRaw + '/' + finalName;
    const record: TransferRecord = {
      transferId: transferId,
      direction: 'upload',
      status: 'transferring',
      rootId: rootId,
      relPath: relPath,
      dirRel: dirRaw,
      dirReal: dirReal,
      finalName: finalName,
      partPath: partPath,
      conflictPolicy: conflictPolicy,
      size: size,
      sha256: sha256,
      chunkSize: chunkSize,
      receivedBytes: 0,
      error: null,
      createdAt: nowIso,
      updatedAt: nowIso,
      completedAt: null
    };
    this.transfers.set(transferId, record);
    return {
      transferId: transferId,
      direction: 'upload',
      status: 'transferring',
      chunkSize: chunkSize,
      maxChunkSize: MAX_CHUNK_BYTES,
      remotePath: relPath,
      receivedBytes: 0,
      totalBytes: size
    };
  }

  private createDownload(body: Record<string, unknown>): Record<string, unknown> {
    const rootId = requireStringField(body.root, 'root');
    const rawPath = requireStringField(body.path, 'path');
    const resolved = this.fileService.resolvePath(rootId, rawPath, { allowEmpty: false });
    if (!fs.existsSync(resolved.absPath)) {
      throw new BridgeError(404, 'file_not_found', 'File does not exist');
    }
    const stat = fs.statSync(resolved.absPath);
    if (!stat.isFile()) {
      throw new BridgeError(400, 'invalid_argument', 'path is not a file');
    }
    this.ensureCapacity();
    const sha256 = sha256OfFile(resolved.absPath);
    const transferId = 'tr_' + crypto.randomBytes(8).toString('hex');
    const nowIso = new Date().toISOString();
    const record: TransferRecord = {
      transferId: transferId,
      direction: 'download',
      status: 'ready',
      rootId: rootId,
      relPath: resolved.relPath,
      absPath: resolved.absPath,
      size: stat.size,
      sha256: sha256,
      chunkSize: DEFAULT_CHUNK_BYTES,
      receivedBytes: 0,
      error: null,
      createdAt: nowIso,
      updatedAt: nowIso,
      completedAt: null
    };
    this.transfers.set(transferId, record);
    return {
      transferId: transferId,
      direction: 'download',
      status: 'ready',
      size: stat.size,
      sha256: sha256,
      modifiedAt: new Date(stat.mtimeMs).toISOString(),
      downloadUrl: '/api/v1/transfers/' + transferId + '/content'
    };
  }

  get(id: string): Record<string, unknown> {
    const record = this.mustGet(id);
    const data: Record<string, unknown> = {
      transferId: record.transferId,
      direction: record.direction,
      status: record.status,
      size: record.size,
      receivedBytes: record.receivedBytes,
      sha256: record.sha256,
      remotePath: record.relPath,
      error: record.error,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      completedAt: record.completedAt
    };
    if (record.direction === 'download') {
      data.downloadUrl = '/api/v1/transfers/' + record.transferId + '/content';
    }
    return data;
  }

  appendChunk(id: string, offsetRaw: unknown, buffer: Buffer): Record<string, unknown> {
    const record = this.mustGet(id);
    if (record.direction !== 'upload') {
      throw new BridgeError(409, 'transfer_state', 'Transfer is not an upload');
    }
    if (record.status !== 'transferring') {
      throw new BridgeError(409, 'transfer_state', 'Transfer is not accepting chunks');
    }
    let offset = -1;
    if (typeof offsetRaw === 'string' && /^[0-9]+$/.test(offsetRaw)) {
      offset = Number(offsetRaw);
    } else if (typeof offsetRaw === 'number' && Number.isInteger(offsetRaw) && offsetRaw >= 0) {
      offset = offsetRaw;
    }
    if (!Number.isInteger(offset) || offset < 0) {
      throw new BridgeError(400, 'invalid_argument', 'offset must be a non-negative integer');
    }
    if (buffer.length === 0) {
      throw new BridgeError(400, 'invalid_argument', 'Chunk must not be empty');
    }
    if (buffer.length > MAX_CHUNK_BYTES) {
      throw new BridgeError(413, 'chunk_too_large', 'Chunk exceeds 4 MiB');
    }
    if (offset !== record.receivedBytes) {
      throw new BridgeError(409, 'offset_mismatch', 'Chunk offset does not match received bytes', false,
        { expectedOffset: record.receivedBytes });
    }
    if (record.receivedBytes + buffer.length > record.size) {
      throw new BridgeError(409, 'size_exceeded', 'Chunk exceeds declared size');
    }
    try {
      fs.appendFileSync(record.partPath ?? '', buffer);
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code === 'ENOSPC') {
        throw new BridgeError(507, 'insufficient_storage', 'Not enough disk space');
      }
      throw new BridgeError(500, 'internal_error', 'Failed to write chunk', true);
    }
    record.receivedBytes += buffer.length;
    record.updatedAt = new Date().toISOString();
    return {
      transferId: record.transferId,
      receivedBytes: record.receivedBytes,
      nextOffset: record.receivedBytes,
      totalBytes: record.size
    };
  }

  complete(id: string, body: Record<string, unknown>): Record<string, unknown> {
    const record = this.mustGet(id);
    const bodySha = requireSha256(body.sha256, 'sha256');
    if (record.status === 'completed') {
      return this.completedPayload(record);
    }
    if (record.status === 'canceled' || record.status === 'failed') {
      throw new BridgeError(409, 'transfer_state', 'Transfer is not active');
    }
    if (record.direction === 'upload') {
      if (record.receivedBytes !== record.size) {
        throw new BridgeError(409, 'incomplete', 'Upload is not complete', false,
          { receivedBytes: record.receivedBytes, totalBytes: record.size });
      }
      const partPath = record.partPath ?? '';
      let actual = '';
      try {
        actual = sha256OfFile(partPath);
      } catch (error) {
        throw new BridgeError(500, 'internal_error', 'Failed to read upload data', true);
      }
      if (actual !== record.sha256 || bodySha !== record.sha256) {
        record.status = 'failed';
        record.error = { code: 'checksum_mismatch', message: 'SHA-256 mismatch' };
        record.updatedAt = new Date().toISOString();
        throw new BridgeError(422, 'checksum_mismatch', 'Uploaded data SHA-256 does not match', false,
          { expected: record.sha256, actual: actual });
      }
      const dirReal = record.dirReal ?? '';
      let finalName = record.finalName ?? '';
      if (record.conflictPolicy === 'keepBoth' && fs.existsSync(path.join(dirReal, finalName))) {
        finalName = uniqueNameInDir(dirReal, finalName);
        record.finalName = finalName;
      }
      const targetAbs = path.join(dirReal, finalName);
      try {
        fs.renameSync(partPath, targetAbs);
      } catch (renameError) {
        const code = (renameError as NodeJS.ErrnoException).code;
        if (code === 'EEXIST' || code === 'EPERM') {
          try {
            fs.rmSync(targetAbs, { force: true });
            fs.renameSync(partPath, targetAbs);
          } catch (retryError) {
            throw new BridgeError(500, 'internal_error', 'Failed to commit upload', true);
          }
        } else {
          throw new BridgeError(500, 'internal_error', 'Failed to commit upload', true);
        }
      }
      record.absPath = targetAbs;
      record.relPath = (record.dirRel ?? '') + '/' + finalName;
      record.partPath = undefined;
      record.status = 'completed';
      record.receivedBytes = record.size;
      record.completedAt = new Date().toISOString();
      record.updatedAt = record.completedAt;
      record.error = null;
      return this.completedPayload(record);
    }
    if (bodySha !== record.sha256) {
      throw new BridgeError(422, 'checksum_mismatch', 'Downloaded data SHA-256 does not match', false,
        { expected: record.sha256, actual: bodySha });
    }
    record.status = 'completed';
    record.completedAt = new Date().toISOString();
    record.updatedAt = record.completedAt;
    record.error = null;
    return this.completedPayload(record);
  }

  getDownloadContent(id: string): { absPath: string; size: number; sha256: string } {
    const record = this.mustGet(id);
    if (record.direction !== 'download') {
      throw new BridgeError(409, 'transfer_state', 'Transfer is not a download');
    }
    if (record.status === 'canceled' || record.status === 'failed') {
      throw new BridgeError(409, 'transfer_state', 'Transfer is not active');
    }
    const absPath = record.absPath ?? '';
    if (absPath.length === 0 || !fs.existsSync(absPath)) {
      throw new BridgeError(404, 'file_not_found', 'File does not exist');
    }
    const stat = fs.statSync(absPath);
    if (record.status === 'ready') {
      record.status = 'transferring';
      record.updatedAt = new Date().toISOString();
    }
    return { absPath: absPath, size: stat.size, sha256: record.sha256 };
  }

  cancel(id: string, retainPart: boolean): Record<string, unknown> {
    const record = this.mustGet(id);
    if (record.status === 'completed') {
      throw new BridgeError(409, 'transfer_state', 'Completed transfer cannot be canceled');
    }
    if (record.status === 'canceled') {
      return { transferId: record.transferId, status: 'canceled' };
    }
    const partPath = record.partPath;
    if (record.direction === 'upload' && partPath !== undefined && partPath.length > 0 && !retainPart) {
      try {
        if (fs.existsSync(partPath)) {
          fs.unlinkSync(partPath);
        }
      } catch (error) {
        // best effort cleanup
      }
    }
    record.status = 'canceled';
    record.updatedAt = new Date().toISOString();
    record.error = null;
    if (!retainPart) {
      record.partPath = undefined;
    }
    return { transferId: record.transferId, status: 'canceled' };
  }
}
