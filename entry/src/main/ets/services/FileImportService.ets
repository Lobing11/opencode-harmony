import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo } from '@kit.CoreFileKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { hexOf } from '../utils/Hex';

/**
 * V1.1-02 PoC: streaming copy from a picker URI (or sandbox path) into the app
 * sandbox without loading the whole file into memory, with a streaming SHA-256
 * and process-memory (PSS) sampling. The copy loop reuses one fixed-size
 * ArrayBuffer and yields to the UI event loop between chunks.
 */
export const COPY_CHUNK_BYTES: number = 1024 * 1024;

export interface CopyProgress {
  copiedBytes: number;
  totalBytes: number;
  elapsedMs: number;
  pssPeakKb: number;
}

export interface CopyResult {
  sourceLabel: string;
  destPath: string;
  totalBytes: number;
  copiedBytes: number;
  elapsedMs: number;
  pssBeforeKb: number;
  pssPeakKb: number;
  pssAfterKb: number;
  sha256Source: string;
  sha256Dest: string;
  hashMatched: boolean;
}

export interface SyntheticResult {
  path: string;
  totalBytes: number;
  elapsedMs: number;
  pssBeforeKb: number;
  pssPeakKb: number;
  pssAfterKb: number;
  sha256: string;
}

export interface ProbeResult {
  accessible: boolean;
  bytesRead: number;
  errorCode: number;
  errorMessage: string;
}

export type ProgressListener = (progress: CopyProgress) => void;

function yieldToUi(): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, 0);
  });
}

export function readPssKb(): number {
  const value: bigint = hidebug.getPss();
  return Number(value);
}

export function ensureDir(dirPath: string): void {
  if (!fileIo.accessSync(dirPath)) {
    fileIo.mkdirSync(dirPath, true);
  }
}

export function deleteFileIfExists(path: string): void {
  try {
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  } catch (error) {
    // Best-effort cleanup; the caller only uses this for temporary PoC files.
  }
}

export function fileSizeOf(path: string): number {
  try {
    if (!fileIo.accessSync(path)) {
      return -1;
    }
    return fileIo.statSync(path).size;
  } catch (error) {
    return -1;
  }
}

export function fileNameFromUri(uri: string): string {
  const queryIndex: number = uri.indexOf('?');
  const withoutQuery: string = queryIndex >= 0 ? uri.substring(0, queryIndex) : uri;
  const slashIndex: number = withoutQuery.lastIndexOf('/');
  const last: string = slashIndex >= 0 ? withoutQuery.substring(slashIndex + 1) : withoutQuery;
  if (last.length === 0) {
    return 'picked_file';
  }
  try {
    return decodeURIComponent(last);
  } catch (error) {
    return last;
  }
}

export function safeFileName(name: string): string {
  const forbidden: string = '\\/:*?"<>|';
  let output: string = '';
  let index: number = 0;
  while (index < name.length) {
    const ch: string = name.charAt(index);
    output += forbidden.indexOf(ch) >= 0 ? '_' : ch;
    index += 1;
  }
  const trimmed: string = output.trim();
  if (trimmed.length === 0 || trimmed === '.' || trimmed === '..') {
    return 'picked_file';
  }
  return trimmed;
}

/**
 * Streaming SHA-256 of a sandbox file: reads fixed-size chunks and feeds them
 * to CryptoArchitectureKit's Md, never holding the whole file in memory.
 */
export async function sha256OfFile(path: string): Promise<string> {
  const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  try {
    const total: number = fileIo.statSync(file.fd).size;
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
    let remaining: number = total;
    while (remaining > 0) {
      const want: number = remaining < COPY_CHUNK_BYTES ? remaining : COPY_CHUNK_BYTES;
      const got: number = fileIo.readSync(file.fd, buffer, { length: want });
      if (got <= 0) {
        break;
      }
      const data: Uint8Array = new Uint8Array(buffer, 0, got);
      md.updateSync({ data: data });
      remaining -= got;
      await yieldToUi();
    }
    const digest: cryptoFramework.DataBlob = md.digestSync();
    return hexOf(digest.data);
  } finally {
    fileIo.closeSync(file);
  }
}

/**
 * Probes whether a previously persisted picker URI can still be opened and read
 * right now. Never throws: the failure code/message is reported to the caller.
 */
export function probeUriAccess(uri: string): ProbeResult {
  if (uri.length === 0) {
    return { accessible: false, bytesRead: 0, errorCode: -1, errorMessage: 'no stored uri' };
  }
  try {
    const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      let want: number = 1;
      if (size > 16) {
        want = 16;
      } else if (size > 0) {
        want = size;
      }
      const buffer: ArrayBuffer = new ArrayBuffer(want);
      const got: number = fileIo.readSync(file.fd, buffer, { length: want });
      return { accessible: true, bytesRead: got, errorCode: 0, errorMessage: '' };
    } finally {
      fileIo.closeSync(file);
    }
  } catch (error) {
    const err: BusinessError = error as BusinessError;
    const code: number = typeof err.code === 'number' ? err.code : -1;
    const message: string = typeof err.message === 'string' ? err.message : 'unknown error';
    return { accessible: false, bytesRead: 0, errorCode: code, errorMessage: message };
  }
}

async function copyOpenSourceToFile(source: fileIo.File, sourceLabel: string, destPath: string,
  onProgress?: ProgressListener): Promise<CopyResult> {
  const startedAt: number = Date.now();
  const pssBefore: number = readPssKb();
  let pssPeak: number = pssBefore;
  let lastSampleAt: number = startedAt;
  let dest: fileIo.File | undefined = undefined;
  try {
    const total: number = fileIo.statSync(source.fd).size;
    dest = fileIo.openSync(destPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    const mdSource: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
    let copied: number = 0;
    while (copied < total) {
      const want: number = total - copied < COPY_CHUNK_BYTES ? total - copied : COPY_CHUNK_BYTES;
      const got: number = fileIo.readSync(source.fd, buffer, { length: want });
      if (got <= 0) {
        break;
      }
      const chunk: ArrayBuffer = got === COPY_CHUNK_BYTES ? buffer : buffer.slice(0, got);
      const written: number = fileIo.writeSync(dest.fd, chunk);
      if (written !== got) {
        throw new Error(`short write at offset ${copied}: ${written}/${got}`);
      }
      mdSource.updateSync({ data: new Uint8Array(chunk) });
      copied += written;
      const now: number = Date.now();
      if (now - lastSampleAt >= 300) {
        const sample: number = readPssKb();
        if (sample > pssPeak) {
          pssPeak = sample;
        }
        lastSampleAt = now;
      }
      if (onProgress !== undefined) {
        onProgress({
          copiedBytes: copied,
          totalBytes: total,
          elapsedMs: now - startedAt,
          pssPeakKb: pssPeak
        });
      }
      await yieldToUi();
    }
    const srcHash: string = hexOf(mdSource.digestSync().data);
    fileIo.closeSync(dest);
    dest = undefined;
    const destHash: string = await sha256OfFile(destPath);
    const pssAfter: number = readPssKb();
    if (pssAfter > pssPeak) {
      pssPeak = pssAfter;
    }
    return {
      sourceLabel: sourceLabel,
      destPath: destPath,
      totalBytes: total,
      copiedBytes: copied,
      elapsedMs: Date.now() - startedAt,
      pssBeforeKb: pssBefore,
      pssPeakKb: pssPeak,
      pssAfterKb: pssAfter,
      sha256Source: srcHash,
      sha256Dest: destHash,
      hashMatched: srcHash === destHash
    };
  } catch (error) {
    if (dest !== undefined) {
      try {
        fileIo.closeSync(dest);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
    deleteFileIfExists(destPath);
    throw error as Error;
  }
}

/** Streaming copy of a picker URI into a sandbox destination path. */
export async function copyUriToSandbox(uri: string, destPath: string, sourceLabel: string,
  onProgress?: ProgressListener): Promise<CopyResult> {
  let source: fileIo.File | undefined = undefined;
  try {
    source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    return await copyOpenSourceToFile(source, sourceLabel, destPath, onProgress);
  } finally {
    if (source !== undefined) {
      try {
        fileIo.closeSync(source);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
  }
}

/** Streaming copy between two sandbox paths (used by the synthetic 100MB test). */
export async function copyPathToFile(sourcePath: string, destPath: string, sourceLabel: string,
  onProgress?: ProgressListener): Promise<CopyResult> {
  return copyUriToSandbox(sourcePath, destPath, sourceLabel, onProgress);
}

/** Creates a deterministic test file of the requested size by streaming 1MB chunks. */
export async function createSyntheticFile(path: string, totalBytes: number,
  onProgress?: ProgressListener): Promise<SyntheticResult> {
  const startedAt: number = Date.now();
  const pssBefore: number = readPssKb();
  let pssPeak: number = pssBefore;
  let lastSampleAt: number = startedAt;
  let file: fileIo.File | undefined = undefined;
  try {
    file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    const patternBuffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
    const pattern: Uint8Array = new Uint8Array(patternBuffer);
    let i: number = 0;
    while (i < pattern.length) {
      pattern[i] = (i * 31 + 7) & 0xff;
      i += 1;
    }
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    let writtenTotal: number = 0;
    while (writtenTotal < totalBytes) {
      const want: number = totalBytes - writtenTotal < COPY_CHUNK_BYTES ? totalBytes - writtenTotal : COPY_CHUNK_BYTES;
      const chunk: ArrayBuffer = want === COPY_CHUNK_BYTES ? patternBuffer : patternBuffer.slice(0, want);
      const written: number = fileIo.writeSync(file.fd, chunk);
      if (written !== want) {
        throw new Error(`short write at offset ${writtenTotal}: ${written}/${want}`);
      }
      md.updateSync({ data: new Uint8Array(chunk) });
      writtenTotal += written;
      const now: number = Date.now();
      if (now - lastSampleAt >= 300) {
        const sample: number = readPssKb();
        if (sample > pssPeak) {
          pssPeak = sample;
        }
        lastSampleAt = now;
      }
      if (onProgress !== undefined) {
        onProgress({
          copiedBytes: writtenTotal,
          totalBytes: totalBytes,
          elapsedMs: now - startedAt,
          pssPeakKb: pssPeak
        });
      }
      await yieldToUi();
    }
    const digestHex: string = hexOf(md.digestSync().data);
    fileIo.closeSync(file);
    file = undefined;
    const pssAfter: number = readPssKb();
    if (pssAfter > pssPeak) {
      pssPeak = pssAfter;
    }
    return {
      path: path,
      totalBytes: totalBytes,
      elapsedMs: Date.now() - startedAt,
      pssBeforeKb: pssBefore,
      pssPeakKb: pssPeak,
      pssAfterKb: pssAfter,
      sha256: digestHex
    };
  } catch (error) {
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
    deleteFileIfExists(path);
    throw error as Error;
  }
}

/**
 * V1.1-03 PoC: streams a sandbox file into the URI returned by
 * DocumentViewPicker.save(). The picker pre-creates the empty target file, so
 * the destination is opened read/write and truncated, then written in the same
 * fixed-size chunks as the import path. After writing, the destination URI is
 * read back through sha256OfFile to verify size and SHA-256.
 */
export async function writePathToUri(sourcePath: string, destUri: string, sourceLabel: string,
  onProgress?: ProgressListener): Promise<CopyResult> {
  const startedAt: number = Date.now();
  const pssBefore: number = readPssKb();
  let pssPeak: number = pssBefore;
  let lastSampleAt: number = startedAt;
  let source: fileIo.File | undefined = undefined;
  let dest: fileIo.File | undefined = undefined;
  try {
    source = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY);
    const total: number = fileIo.statSync(source.fd).size;
    dest = fileIo.openSync(destUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    const mdSource: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
    let copied: number = 0;
    while (copied < total) {
      const want: number = total - copied < COPY_CHUNK_BYTES ? total - copied : COPY_CHUNK_BYTES;
      const got: number = fileIo.readSync(source.fd, buffer, { length: want });
      if (got <= 0) {
        break;
      }
      const chunk: ArrayBuffer = got === COPY_CHUNK_BYTES ? buffer : buffer.slice(0, got);
      const written: number = fileIo.writeSync(dest.fd, chunk);
      if (written !== got) {
        throw new Error(`short write at offset ${copied}: ${written}/${got}`);
      }
      mdSource.updateSync({ data: new Uint8Array(chunk) });
      copied += written;
      const now: number = Date.now();
      if (now - lastSampleAt >= 300) {
        const sample: number = readPssKb();
        if (sample > pssPeak) {
          pssPeak = sample;
        }
        lastSampleAt = now;
      }
      if (onProgress !== undefined) {
        onProgress({
          copiedBytes: copied,
          totalBytes: total,
          elapsedMs: now - startedAt,
          pssPeakKb: pssPeak
        });
      }
      await yieldToUi();
    }
    const srcHash: string = hexOf(mdSource.digestSync().data);
    fileIo.closeSync(dest);
    dest = undefined;
    fileIo.closeSync(source);
    source = undefined;
    const destHash: string = await sha256OfFile(destUri);
    const pssAfter: number = readPssKb();
    if (pssAfter > pssPeak) {
      pssPeak = pssAfter;
    }
    return {
      sourceLabel: sourceLabel,
      destPath: destUri,
      totalBytes: total,
      copiedBytes: copied,
      elapsedMs: Date.now() - startedAt,
      pssBeforeKb: pssBefore,
      pssPeakKb: pssPeak,
      pssAfterKb: pssAfter,
      sha256Source: srcHash,
      sha256Dest: destHash,
      hashMatched: srcHash === destHash
    };
  } finally {
    if (dest !== undefined) {
      try {
        fileIo.closeSync(dest);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
    if (source !== undefined) {
      try {
        fileIo.closeSync(source);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
  }
}
