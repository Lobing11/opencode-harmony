import {
  ChunkResult,
  DownloadCreateResult,
  TransferCompleteResult,
  TransferStateResult,
  UploadCreateResult
} from './BridgeTypes';

/** Cancellation flag shared between the transfer engine and an in-flight HTTP stream. */
export class CancelFlag {
  private cancelled: boolean = false;
  private action: (() => void) | undefined = undefined;

  cancel(): void {
    this.cancelled = true;
    const action: (() => void) | undefined = this.action;
    if (action !== undefined) {
      action();
    }
  }

  isCancelled(): boolean {
    return this.cancelled;
  }

  setAction(action: () => void): void {
    this.action = action;
    if (this.cancelled) {
      action();
    }
  }

  clearAction(): void {
    this.action = undefined;
  }
}

export interface UploadCreateInput {
  root: string;
  dir: string;
  name: string;
  size: number;
  sha256: string;
  chunkSize: number;
  conflictPolicy: string;
}

export interface DownloadCreateInput {
  root: string;
  path: string;
}

export interface DownloadStreamResult {
  statusCode: number;
}

export type DownloadChunkHandler = (chunk: ArrayBuffer) => void;

/** Bridge transfer endpoints; implemented by BridgeTransferClient, faked in host tests. */
export interface TransferGateway {
  createUpload(host: string, port: number, caPath: string, token: string, request: UploadCreateInput): Promise<UploadCreateResult>;
  createDownload(host: string, port: number, caPath: string, token: string, request: DownloadCreateInput): Promise<DownloadCreateResult>;
  getTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<TransferStateResult>;
  putChunk(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    data: ArrayBuffer): Promise<ChunkResult>;
  completeTransfer(host: string, port: number, caPath: string, token: string, transferId: string,
    sha256: string): Promise<TransferCompleteResult>;
  cancelTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<void>;
  streamDownload(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    cancel: CancelFlag, onChunk: DownloadChunkHandler): Promise<DownloadStreamResult>;
}
