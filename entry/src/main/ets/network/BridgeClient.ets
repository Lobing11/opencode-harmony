import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BridgeError, BridgeErrorKind, bridgeErrorFromResponse, bridgeProtocolError } from './BridgeError';
import { PairingCertInfo, PairingGateway, PairingVerifyResult } from './BridgeTypes';

interface RawCertEnvelope {
  data?: RawCertData;
}

interface RawCertData {
  certPem?: string;
  fingerprint?: string;
}

interface RawVerifyEnvelope {
  data?: RawVerifyData;
}

interface RawVerifyData {
  deviceId?: string;
  token?: string;
  bridgeName?: string;
  protocolVersion?: string;
  serverTime?: string;
  certFingerprint?: string;
}

interface HttpTextResult {
  status: number;
  body: string;
}

interface PairingVerifyBody {
  code: string;
  deviceName: string;
}

function toTransportBridgeError(error: Object): BridgeError {
  const err: BusinessError = error as BusinessError;
  const code: number = typeof err.code === 'number' ? err.code : -1;
  const message: string = typeof err.message === 'string' ? err.message : String(error);
  const lower: string = message.toLowerCase();
  if (lower.indexOf('timeout') >= 0 || lower.indexOf('timed out') >= 0 || code === 2300028) {
    return new BridgeError(BridgeErrorKind.Timeout, '连接超时，请检查电脑地址与网络后重试', 0, 'timeout', true);
  }
  if (lower.indexOf('ssl') >= 0 || lower.indexOf('certificate') >= 0 || lower.indexOf('tls') >= 0 || code === 2300060 || code === 2300077) {
    return new BridgeError(BridgeErrorKind.Tls, '电脑身份校验失败（证书指纹不一致或证书无效）', 0, 'tls_error', false);
  }
  return new BridgeError(BridgeErrorKind.Connection, '无法连接到电脑，请确认电脑已启动 Bridge 并与手机在同一网络', 0, 'connection', true);
}

export class BridgeClient implements PairingGateway {
  private baseUrl(host: string, port: number): string {
    return 'https://' + host + ':' + port;
  }

  private async send(url: string, options: http.HttpRequestOptions): Promise<HttpTextResult> {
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

  /**
   * Fetch the Bridge certificate for pairing. The certificate is public
   * bootstrap data; TLS validation is skipped only for this request and the
   * caller must compare the locally computed fingerprint with the QR/manual
   * value before trusting it for any other call (via caPath).
   */
  async fetchCertificate(host: string, port: number): Promise<PairingCertInfo> {
    const header: Record<string, string> = { 'Accept': 'application/json' };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 8000,
      readTimeout: 8000,
      expectDataType: http.HttpDataType.STRING,
      remoteValidation: 'skip'
    };
    const result: HttpTextResult = await this.send(this.baseUrl(host, port) + '/api/v1/pairing/cert', options);
    if (result.status !== 200) {
      throw bridgeErrorFromResponse(result.status, result.body);
    }
    let parsed: RawCertEnvelope;
    try {
      parsed = JSON.parse(result.body) as RawCertEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Bridge returned an invalid certificate response', result.status);
    }
    const data: RawCertData | undefined = parsed.data;
    if (data === undefined || data === null || typeof data.certPem !== 'string' || typeof data.fingerprint !== 'string') {
      throw bridgeProtocolError('Bridge returned an incomplete certificate response', result.status);
    }
    const info: PairingCertInfo = { certPem: data.certPem, fingerprint: data.fingerprint };
    return info;
  }

  async verifyPairing(host: string, port: number, caPath: string, code: string, deviceName: string): Promise<PairingVerifyResult> {
    const header: Record<string, string> = { 'Accept': 'application/json', 'Content-Type': 'application/json' };
    const body: PairingVerifyBody = { code: code, deviceName: deviceName };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: header,
      extraData: JSON.stringify(body),
      caPath: caPath,
      connectTimeout: 10000,
      readTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    };
    const result: HttpTextResult = await this.send(this.baseUrl(host, port) + '/api/v1/pairing/verify', options);
    if (result.status !== 200) {
      throw bridgeErrorFromResponse(result.status, result.body);
    }
    let parsed: RawVerifyEnvelope;
    try {
      parsed = JSON.parse(result.body) as RawVerifyEnvelope;
    } catch (error) {
      throw bridgeProtocolError('Bridge returned an invalid pairing response', result.status);
    }
    const data: RawVerifyData | undefined = parsed.data;
    if (data === undefined || data === null || typeof data.deviceId !== 'string' || typeof data.token !== 'string'
      || typeof data.bridgeName !== 'string' || typeof data.protocolVersion !== 'string') {
      throw bridgeProtocolError('Bridge returned an incomplete pairing response', result.status);
    }
    const verified: PairingVerifyResult = {
      deviceId: data.deviceId,
      token: data.token,
      bridgeName: data.bridgeName,
      protocolVersion: data.protocolVersion,
      certFingerprint: typeof data.certFingerprint === 'string' ? data.certFingerprint : '',
      serverTime: typeof data.serverTime === 'string' ? data.serverTime : ''
    };
    return verified;
  }

  async ping(host: string, port: number, caPath: string): Promise<boolean> {
    try {
      const header: Record<string, string> = { 'Accept': 'application/json' };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: header,
        caPath: caPath,
        connectTimeout: 3000,
        readTimeout: 3000,
        expectDataType: http.HttpDataType.STRING
      };
      const result: HttpTextResult = await this.send(this.baseUrl(host, port) + '/api/v1/info', options);
      return result.status === 200;
    } catch (error) {
      return false;
    }
  }
}
