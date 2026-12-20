import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BridgeError, BridgeErrorKind, bridgeErrorFromResponse, bridgeProtocolError } from './BridgeError';
import { RemoteEntry, RemoteListResult, RemoteRoot } from './BridgeTypes';
import { FsGateway } from './FsGateway';

interface TextResponse {
  status: number;
  body: string;
}

interface RawRootsEnvelope {
  data?: RawRoot[];
}

interface RawRoot {
  id?: string;
  name?: string;
  readOnly?: boolean;
}

interface RawListEnvelope {
  data?: RawEntry[];
  cursor?: string | null;
}

interface RawEntry {
  name?: string;
  type?: string;
  size?: number;
  modifiedAt?: string;
}

function toTransportBridgeError(error: Object): BridgeError {
  const err: BusinessError = error as BusinessError;
  const code: number = typeof err.code === 'number' ? err.code : -1;
  const message: string = typeof err.message === 'string' ? err.message : String(error);
  const lower: string = message.toLowerCase();
  if (lower.indexOf('timeout') >= 0 || lower.indexOf('timed out') >= 0 || code === 2300028) {
    return new BridgeError(BridgeErrorKind.Timeout, 'Bridge request timed out', 0, 'timeout', true);
  }
  if (lower.indexOf('ssl') >= 0 || lower.indexOf('certificate') >= 0 || lower.indexOf('tls') >= 0 || code === 2300060 || code === 2300077) {
    return new BridgeError(BridgeErrorKind.Tls, 'Bridge certificate validation failed', 0, 'tls_error', false);
  }
  return new BridgeError(BridgeErrorKind.Connection, 'Bridge connection failed', 0, 'connection', true);
}

export class BridgeFsClient implements FsGateway {
  private baseUrl(host: string, port: number): string {
    return 'https://' + host + ':' + port;
  }

  private async getJson(url: string, caPath: string, token: string): Promise<TextResponse> {
    const request: http.HttpRequest = http.createHttp();
    try {
      const header: Record<string, string> = {
        'Accept': 'application/json',
        'Authorization': 'Bearer ' + token
      };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: header,
        caPath: caPath,
        connectTimeout: 8000,
        readTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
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

  async listRoots(host: string, port: number, caPath: string, token: string): Promise<RemoteRoot[]> {
    const response: TextResponse = await this.getJson(this.baseUrl(host, port) + '/api/v1/fs/roots', caPath, token);
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawRootsEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawRootsEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid fs roots response', response.status);
    }
    const raw: RawRoot[] | undefined = envelope.data;
    if (raw === undefined || raw === null || !Array.isArray(raw)) {
      throw bridgeProtocolError('Incomplete fs roots response', response.status);
    }
    const roots: RemoteRoot[] = [];
    let index: number = 0;
    while (index < raw.length) {
      const item: RawRoot = raw[index];
      if (typeof item.id === 'string' && typeof item.name === 'string') {
        const root: RemoteRoot = { id: item.id, name: item.name, readOnly: item.readOnly === true };
        roots.push(root);
      }
      index += 1;
    }
    return roots;
  }

  async list(host: string, port: number, caPath: string, token: string, root: string, path: string, cursor: string,
    limit: number): Promise<RemoteListResult> {
    let url: string = this.baseUrl(host, port) + '/api/v1/fs/list?root=' + encodeURIComponent(root)
      + '&path=' + encodeURIComponent(path) + '&limit=' + limit.toString();
    if (cursor.length > 0) {
      url += '&cursor=' + encodeURIComponent(cursor);
    }
    const response: TextResponse = await this.getJson(url, caPath, token);
    if (response.status !== 200) {
      throw bridgeErrorFromResponse(response.status, response.body);
    }
    let envelope: RawListEnvelope;
    try {
      envelope = JSON.parse(response.body) as RawListEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Invalid fs list response', response.status);
    }
    const raw: RawEntry[] | undefined = envelope.data;
    if (raw === undefined || raw === null || !Array.isArray(raw)) {
      throw bridgeProtocolError('Incomplete fs list response', response.status);
    }
    const entries: RemoteEntry[] = [];
    let index: number = 0;
    while (index < raw.length) {
      const item: RawEntry = raw[index];
      if (typeof item.name === 'string' && typeof item.type === 'string') {
        const entry: RemoteEntry = {
          name: item.name,
          type: item.type,
          size: typeof item.size === 'number' ? item.size : 0,
          modifiedAt: typeof item.modifiedAt === 'string' ? item.modifiedAt : ''
        };
        entries.push(entry);
      }
      index += 1;
    }
    const result: RemoteListResult = {
      entries: entries,
      cursor: typeof envelope.cursor === 'string' ? envelope.cursor : ''
    };
    return result;
  }
}
