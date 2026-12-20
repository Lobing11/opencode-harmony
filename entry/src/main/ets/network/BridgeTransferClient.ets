import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BridgeError, BridgeErrorKind, bridgeErrorFromResponse, bridgeProtocolError } from './BridgeError';
import {
  ChunkResult,
  DownloadCreateResult,
  TransferCompleteResult,
  TransferStateResult,
  UploadCreateResult
} from './BridgeTypes';
import {
  CancelFlag,
  DownloadChunkHandler,
  DownloadCreateInput,
  DownloadStreamResult,
  TransferGateway,
  UploadCreateInput
} from './TransferGateway';

interface TextResponse {
  status: number;
  body: string;
}

interface UploadCreateBody {
  direction: string;
  root: string;
  dir: string;
  name: string;
  size: number;
  sha256: string;
  chunkSize: number;
  conflictPolicy?: string;
}

interface DownloadCreateBody {
  direction: string;
  root: string;
  path: string;
}

interface CompleteBody {
  sha256: string;
}

interface RawEnvelope {
  data?: Object;
}

interface RawUploadData {
  transferId?: string;
  chunkSize?: number;
  maxChunkSize?: number;
  remotePath?: string;
  receivedBytes?: number;
  totalBytes?: number;
}

interface RawDownloadData {
  transferId?: string;
  status?: string;
  size?: number;
  sha256?: string;
  modifiedAt?: string;
}

interface RawStateData {
  transferId?: string;
  direction?: string;
  status?: string;
  size?: number;
  receivedBytes?: number;
  sha256?: string;
  remotePath?: string;
  chunkSize?: number;
}

interface RawChunkData {
  transferId?: string;
  receivedBytes?: number;
  nextOffset?: number;
  totalBytes?: number;
}

interface RawCompleteData {
  transferId?: string;
  status?: string;
  remotePath?: string;
  size?: number;
  sha256?: string;
  verified?: boolean;
  completedAt?: string;
}

function toTransportBridgeError(error: Object): BridgeError {
  const err: BusinessError = error as BusinessError;
  const code: number = typeof err.code === 'number' ? err.code : -1;
  const message: string = typeof err.message === 'string' ? err.message : String(error);
  const lower: string = message.toLowerCase();
  if (lower.indexOf('timeout') >= 0 || lower.indexOf('timed out') >= 0 || code === 2300028) {
    return new BridgeError(BridgeErrorKind.Timeout, 'Transfer timed out', 0, 'timeout', true);
  }
  if (lower.indexOf('ssl') >= 0 || lower.indexOf('certificate') >= 0 || lower.indexOf('tls') >= 0 || code === 2300060 || code === 2300077) {
    return new BridgeError(BridgeErrorKind.Tls, 'Bridge certificate validation failed', 0, 'tls_error', false);
  }
  return new BridgeError(BridgeErrorKind.Connection, 'Bridge connection failed', 0, 'connection', true);
}

export class BridgeTransferClient implements TransferGateway {
  private baseUrl(host: string, port: number): string {
    return 'https://' + host + ':' + port;
  }

  private authHeaders(token: string, json: boolean): Record<string, string> {
    if (json) {
      return {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ' + token
      };
    }
    return { 'Accept': 'application/json', 'Authorization': 'Bearer ' + token };
  }

  private async send(url: string, options: http.HttpRequestOptions): Promise<TextResponse> {
    const request: http.HttpRequest = http.createHttp();
    try {
      let response: http.HttpResponse;
      try {
        response = await request.request(url, options);
      } catch (error) {
        throw toTransportBridgeError(error as Object);
      }
      const body: string = typeof response.result === 'string' ? response.result : '';
      return { status: response.responseCode, body: body };
    } finally {
      request.destroy();
    }
  }

  private async sendJson(method: http.RequestMethod, url: string, caPath: string, token: string,
    bodyJson: string): Promise<TextResponse> {
    const options: http.HttpRequestOptions = {
      method: method,
      header: this.authHeaders(token, bodyJson.length > 0),
      extraData: bodyJson,
      caPath: caPath,
      connectTimeout: 10000,
      readTimeout: 30000,
      expectDataType: http.HttpDataType.STRING
    };
    return await this.send(url, options);
  }

  async createUpload(host: string, port: number, caPath: string, token: string,
    request: UploadCreateInput): Promise<UploadCreateResult> {
    const body: UploadCreateBody = {
      direction: 'upload',
      root: request.root,
      dir: request.dir,
      name: request.name,
      size: request.size,
      sha256: request.sha256,
      chunkSize: request.chunkSize
    };
    if (request.conflictPolicy === 'keepBoth' || request.conflictPolicy === 'overwrite') {
      body.conflictPolicy = request.conflictPolicy;
    }
    const response: TextResponse = await this.sendJson(http.RequestMethod.POST,
      this.baseUrl(host, port) + '/api/v1/transfers', caPath, token, JSON.stringify(body));
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid transfer create response', response.status);
    }
    const data: RawUploadData | undefined = envelope.data as RawUploadData | undefined;
    if (data === undefined || data === null || typeof data.transferId !== 'string' || typeof data.remotePath !== 'string'
      || typeof data.totalBytes !== 'number' || typeof data.receivedBytes !== 'number' || typeof data.chunkSize !== 'number') {
      throw bridgeProtocolError('Incomplete transfer create response', response.status);
    }
    const result: UploadCreateResult = {
      transferId: data.transferId,
      chunkSize: data.chunkSize,
      maxChunkSize: typeof data.maxChunkSize === 'number' ? data.maxChunkSize : 4194304,
      remotePath: data.remotePath,
      receivedBytes: data.receivedBytes,
      totalBytes: data.totalBytes
    };
    return result;
  }

  async createDownload(host: string, port: number, caPath: string, token: string,
    request: DownloadCreateInput): Promise<DownloadCreateResult> {
    const body: DownloadCreateBody = { direction: 'download', root: request.root, path: request.path };
    const response: TextResponse = await this.sendJson(http.RequestMethod.POST,
      this.baseUrl(host, port) + '/api/v1/transfers', caPath, token, JSON.stringify(body));
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid download create response', response.status);
    }
    const data: RawDownloadData | undefined = envelope.data as RawDownloadData | undefined;
    if (data === undefined || data === null || typeof data.transferId !== 'string' || typeof data.size !== 'number'
      || typeof data.sha256 !== 'string') {
      throw bridgeProtocolError('Incomplete download create response', response.status);
    }
    const result: DownloadCreateResult = {
      transferId: data.transferId,
      status: typeof data.status === 'string' ? data.status : 'ready',
      size: data.size,
      sha256: data.sha256,
      modifiedAt: typeof data.modifiedAt === 'string' ? data.modifiedAt : ''
    };
    return result;
  }

  async getTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<TransferStateResult> {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: this.authHeaders(token, false),
      caPath: caPath,
      connectTimeout: 10000,
      readTimeout: 30000,
      expectDataType: http.HttpDataType.STRING
    };
    const response: TextResponse = await this.send(
      this.baseUrl(host, port) + '/api/v1/transfers/' + transferId, options);
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid transfer state response', response.status);
    }
    const data: RawStateData | undefined = envelope.data as RawStateData | undefined;
    if (data === undefined || data === null || typeof data.transferId !== 'string' || typeof data.status !== 'string'
      || typeof data.size !== 'number' || typeof data.receivedBytes !== 'number') {
      throw bridgeProtocolError('Incomplete transfer state response', response.status);
    }
    const result: TransferStateResult = {
      transferId: data.transferId,
      direction: typeof data.direction === 'string' ? data.direction : '',
      status: data.status,
      size: data.size,
      receivedBytes: data.receivedBytes,
      sha256: typeof data.sha256 === 'string' ? data.sha256 : '',
      remotePath: typeof data.remotePath === 'string' ? data.remotePath : ''
    };
    if (typeof data.chunkSize === 'number') {
      result.chunkSize = data.chunkSize;
    }
    return result;
  }

  async putChunk(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    data: ArrayBuffer): Promise<ChunkResult> {
    const header: Record<string, string> = {
      'Accept': 'application/json',
      'Content-Type': 'application/octet-stream',
      'Authorization': 'Bearer ' + token
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.PUT,
      header: header,
      extraData: data,
      caPath: caPath,
      connectTimeout: 10000,
      readTimeout: 60000,
      expectDataType: http.HttpDataType.STRING
    };
    const response: TextResponse = await this.send(
      this.baseUrl(host, port) + '/api/v1/transfers/' + transferId + '/chunk?offset=' + offset.toString(), options);
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid chunk response', response.status);
    }
    const chunkData: RawChunkData | undefined = envelope.data as RawChunkData | undefined;
    if (chunkData === undefined || chunkData === null || typeof chunkData.transferId !== 'string'
      || typeof chunkData.receivedBytes !== 'number' || typeof chunkData.nextOffset !== 'number'
      || typeof chunkData.totalBytes !== 'number') {
      throw bridgeProtocolError('Incomplete chunk response', response.status);
    }
    const result: ChunkResult = {
      transferId: chunkData.transferId,
      receivedBytes: chunkData.receivedBytes,
      nextOffset: chunkData.nextOffset,
      totalBytes: chunkData.totalBytes
    };
    return result;
  }

  async completeTransfer(host: string, port: number, caPath: string, token: string, transferId: string,
    sha256: string): Promise<TransferCompleteResult> {
    const body: CompleteBody = { sha256: sha256 };
    const response: TextResponse = await this.sendJson(http.RequestMethod.POST,
      this.baseUrl(host, port) + '/api/v1/transfers/' + transferId + '/complete', caPath, token, JSON.stringify(body));
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid complete response', response.status);
    }
    const data: RawCompleteData | undefined = envelope.data as RawCompleteData | undefined;
    if (data === undefined || data === null || typeof data.transferId !== 'string' || typeof data.status !== 'string'
      || typeof data.size !== 'number' || typeof data.sha256 !== 'string' || typeof data.verified !== 'boolean') {
      throw bridgeProtocolError('Incomplete complete response', response.status);
    }
    const result: TransferCompleteResult = {
      transferId: data.transferId,
      status: data.status,
      remotePath: typeof data.remotePath === 'string' ? data.remotePath : '',
      size: data.size,
      sha256: data.sha256,
      verified: data.verified,
      completedAt: typeof data.completedAt === 'string' ? data.completedAt : ''
    };
    return result;
  }

  async cancelTransfer(host: string, port: number, caPath: string, token: string, transferId: string): Promise<void> {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.DELETE,
      header: this.authHeaders(token, false),
      caPath: caPath,
      connectTimeout: 10000,
      readTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    };
    const response: TextResponse = await this.send(
      this.baseUrl(host, port) + '/api/v1/transfers/' + transferId, options);
    if (response.status === 200 || response.status === 404) {
      return;
    }
    throw bridgeErrorFromResponse(response.status, response.body);
  }

  async streamDownload(host: string, port: number, caPath: string, token: string, transferId: string, offset: number,
    cancel: CancelFlag, onChunk: DownloadChunkHandler): Promise<DownloadStreamResult> {
    const request: http.HttpRequest = http.createHttp();
    try {
      const header: Record<string, string> = {
        'Accept': 'application/octet-stream',
        'Authorization': 'Bearer ' + token
      };
      if (offset > 0) {
        header['Range'] = 'bytes=' + offset.toString() + '-';
      }
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: header,
        caPath: caPath,
        connectTimeout: 10000,
        readTimeout: 60000
      };
      request.on('dataReceive', (data: ArrayBuffer) => {
        if (!cancel.isCancelled() && data.byteLength > 0) {
          onChunk(data);
        }
      });
      cancel.setAction(() => {
        try {
          request.destroy();
        } catch (error) {
          // request already settled
        }
      });
      let statusCode: number = 0;
      try {
        statusCode = await request.requestInStream(
          this.baseUrl(host, port) + '/api/v1/transfers/' + transferId + '/content', options);
      } catch (error) {
        if (cancel.isCancelled()) {
          throw new BridgeError(BridgeErrorKind.Http, 'Transfer cancelled', 0, 'canceled', false);
        }
        throw toTransportBridgeError(error as Object);
      }
      if (statusCode !== 200 && statusCode !== 206) {
        throw bridgeErrorFromResponse(statusCode, '');
      }
      const result: DownloadStreamResult = { statusCode: statusCode };
      return result;
    } finally {
      cancel.clearAction();
      try {
        request.off('dataReceive');
      } catch (error) {
        // ignore listener cleanup failure
      }
      request.destroy();
    }
  }
}
