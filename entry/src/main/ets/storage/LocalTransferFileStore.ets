import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import {
  DownloadHashResult,
  DownloadWriter,
  LocalFileStat,
  TransferFileStore
} from '../services/TransferService';
import { hexOf } from '../utils/Hex';

const CHUNK_BYTES: number = 1024 * 1024;

function yieldToUi(): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, 0);
  });
}

function ensureParentDir(filePath: string): void {
  const slash: number = filePath.lastIndexOf('/');
  if (slash <= 0) {
    return;
  }
  const dir: string = filePath.substring(0, slash);
  if (!fileIo.accessSync(dir)) {
    fileIo.mkdirSync(dir, true);
  }
}

function digestOf(md: cryptoFramework.Md): string {
  const digest: cryptoFramework.DataBlob = md.digestSync();
  return hexOf(digest.data);
}

class LocalDownloadWriter implements DownloadWriter {
  private fd: number = -1;
  private md: cryptoFramework.Md;
  private size: number = 0;
  private closed: boolean = false;

  constructor(fd: number, md: cryptoFramework.Md, initialSize: number) {
    this.fd = fd;
    this.md = md;
    this.size = initialSize;
  }

  write(data: ArrayBuffer): void {
    if (this.closed || this.fd < 0) {
      throw new Error('Download writer is closed');
    }
    const written: number = fileIo.writeSync(this.fd, data);
    if (written !== data.byteLength) {
      throw new Error('Short file write');
    }
    this.md.updateSync({ data: new Uint8Array(data) });
    this.size += written;
  }

  finish(): DownloadHashResult {
    if (!this.closed) {
      this.closed = true;
      if (this.fd >= 0) {
        fileIo.closeSync(this.fd);
        this.fd = -1;
      }
    }
    const result: DownloadHashResult = { size: this.size, sha256: digestOf(this.md) };
    return result;
  }

  abort(): void {
    if (!this.closed) {
      this.closed = true;
      if (this.fd >= 0) {
        try {
          fileIo.closeSync(this.fd);
        } catch (error) {
          // ignore close failure while aborting
        }
        this.fd = -1;
      }
    }
  }
}

function hashExistingPart(path: string, md: cryptoFramework.Md): number {
  let file: fileIo.File | undefined = undefined;
  let total: number = 0;
  try {
    file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    total = fileIo.statSync(file.fd).size;
    let remaining: number = total;
    while (remaining > 0) {
      const want: number = remaining < CHUNK_BYTES ? remaining : CHUNK_BYTES;
      const buffer: ArrayBuffer = new ArrayBuffer(want);
      const got: number = fileIo.readSync(file.fd, buffer, { length: want });
      if (got <= 0) {
        break;
      }
      md.updateSync({ data: new Uint8Array(buffer, 0, got) });
      remaining -= got;
    }
    return total - remaining;
  } finally {
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (error) {
        // ignore close failure
      }
    }
  }
}

/** Device-side TransferFileStore: sandbox reads, native streaming SHA-256 and atomic .part commit. */
export class LocalTransferFileStore implements TransferFileStore {
  async stat(path: string): Promise<LocalFileStat | undefined> {
    try {
      if (!fileIo.accessSync(path)) {
        return undefined;
      }
      const st: fileIo.Stat = fileIo.statSync(path);
      const result: LocalFileStat = { size: st.size, modifiedAtMs: st.mtime * 1000 };
      return result;
    } catch (error) {
      return undefined;
    }
  }

  async readChunk(path: string, offset: number, length: number): Promise<ArrayBuffer> {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const buffer: ArrayBuffer = new ArrayBuffer(length);
      const got: number = fileIo.readSync(file.fd, buffer, { offset: offset, length: length });
      if (got <= 0) {
        throw new Error('Empty read');
      }
      if (got === length) {
        return buffer;
      }
      return buffer.slice(0, got);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (error) {
          // ignore close failure
        }
      }
    }
  }

  /** Native streaming SHA-256 with event-loop yields so large files never block the UI thread. */
  async hashFile(path: string): Promise<string> {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
      const total: number = fileIo.statSync(file.fd).size;
      let remaining: number = total;
      const buffer: ArrayBuffer = new ArrayBuffer(CHUNK_BYTES);
      while (remaining > 0) {
        const want: number = remaining < CHUNK_BYTES ? remaining : CHUNK_BYTES;
        const got: number = fileIo.readSync(file.fd, buffer, { length: want });
        if (got <= 0) {
          break;
        }
        md.updateSync({ data: new Uint8Array(buffer, 0, got) });
        remaining -= got;
        await yieldToUi();
      }
      if (remaining > 0) {
        throw new Error('Short read while hashing');
      }
      return digestOf(md);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (error) {
          // ignore close failure
        }
      }
    }
  }

  openDownloadWriter(tempPath: string, append: boolean): DownloadWriter {
    ensureParentDir(tempPath);
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    let initialSize: number = 0;
    if (append && fileIo.accessSync(tempPath)) {
      initialSize = hashExistingPart(tempPath, md);
      const file: fileIo.File = fileIo.openSync(tempPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.APPEND);
      return new LocalDownloadWriter(file.fd, md, initialSize);
    }
    const file: fileIo.File = fileIo.openSync(tempPath,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    return new LocalDownloadWriter(file.fd, md, 0);
  }

  async commitDownload(tempPath: string, finalPath: string): Promise<void> {
    ensureParentDir(finalPath);
    try {
      fileIo.renameSync(tempPath, finalPath);
      return;
    } catch (firstError) {
      // Target may already exist on some filesystems: keep it as .old until the swap succeeds.
    }
    const backupPath: string = finalPath + '.old';
    if (fileIo.accessSync(backupPath)) {
      fileIo.unlinkSync(backupPath);
    }
    let movedExisting: boolean = false;
    try {
      if (fileIo.accessSync(finalPath)) {
        fileIo.renameSync(finalPath, backupPath);
        movedExisting = true;
      }
      fileIo.renameSync(tempPath, finalPath);
      if (movedExisting && fileIo.accessSync(backupPath)) {
        fileIo.unlinkSync(backupPath);
      }
    } catch (error) {
      if (movedExisting && fileIo.accessSync(backupPath)) {
        try {
          fileIo.renameSync(backupPath, finalPath);
        } catch (restoreError) {
          // leave backup in place if restore fails
        }
      }
      throw new Error('Failed to commit download file');
    }
  }

  async deleteFile(path: string): Promise<void> {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (error) {
      // best-effort cleanup
    }
  }
}
