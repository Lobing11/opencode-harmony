// DEBUG-ONLY (V1.1 Sprint 1 PoC): referenced only by the unregistered PoC pages; not used by release entry points.
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http, webSocket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { hexOf } from '../utils/Hex';
import { readPssKb } from './FileImportService';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkPoc';

export type NetProgressCallback = (received: number, total: number) => void;

export interface DownloadPocResult {
  ok: boolean;
  cancelled: boolean;
  statusCode: number;
  receivedBytes: number;
  elapsedMs: number;
  pssPeakKb: number;
  destPath: string;
  errorCode: number;
  errorMessage: string;
}

export interface UploadPocResult {
  ok: boolean;
  cancelled: boolean;
  sentBytes: number;
  totalBytes: number;
  serverReceived: number;
  localSha256: string;
  serverSha256: string;
  hashMatched: boolean;
  elapsedMs: number;
  errorCode: number;
  errorMessage: string;
}

export interface WsPocResult {
  ok: boolean;
  connected: boolean;
  sentText: string;
  receivedText: string;
  elapsedMs: number;
  errorCode: number;
  errorMessage: string;
}

export interface HttpsPocResult {
  ok: boolean;
  statusCode: number;
  body: string;
  elapsedMs: number;
  errorCode: number;
  errorMessage: string;
}

export interface CertFetchResult {
  ok: boolean;
  bytes: number;
  destPath: string;
  errorCode: number;
  errorMessage: string;
}

interface HttpTextResult {
  statusCode: number;
  body: string;
  errorCode: number;
  errorMessage: string;
}

export interface UploadServerStatus {
  received: number;
  total: number;
  sha256: string;
}

function errorCodeOf(error: Object): number {
  const err: BusinessError = error as BusinessError;
  return typeof err.code === 'number' ? err.code : -1;
}

function errorMessageOf(error: Object): string {
  const err: BusinessError = error as BusinessError;
  return typeof err.message === 'string' ? err.message : String(error);
}

async function httpText(url: string, options: http.HttpRequestOptions): Promise<HttpTextResult> {
  const request: http.HttpRequest = http.createHttp();
  try {
    const response: http.HttpResponse = await request.request(url, options);
    const body: string = typeof response.result === 'string' ? response.result : '';
    return { statusCode: response.responseCode, body: body, errorCode: 0, errorMessage: '' };
  } catch (error) {
    return { statusCode: 0, body: '', errorCode: errorCodeOf(error as Object), errorMessage: errorMessageOf(error as Object) };
  } finally {
    request.destroy();
  }
}

/**
 * V1.1-05 PoC: streaming GET via HttpRequest.requestInStream(). Each
 * dataReceive chunk is written straight to the sandbox file and counted;
 * cancelAfterBytes > 0 calls request.destroy() once that many bytes arrived
 * (expected rejection is reported as an intentional cancellation).
 */
export async function streamDownload(url: string, destPath: string, cancelAfterBytes: number,
  onProgress?: NetProgressCallback): Promise<DownloadPocResult> {
  const startedAt: number = Date.now();
  let pssPeak: number = readPssKb();
  let received: number = 0;
  let statusCode: number = 0;
  let cancelled: boolean = false;
  let active: boolean = true;
  let errorCode: number = 0;
  let errorMessage: string = '';
  let fd: number = -1;
  let nextLogBytes: number = 4 * 1024 * 1024;
  const request: http.HttpRequest = http.createHttp();
  try {
    fd = fileIo.openSync(destPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
    const header: Record<string, string> = { 'Accept': 'application/octet-stream' };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 10000,
      readTimeout: 60000
    };
    request.on('dataReceive', (data: ArrayBuffer) => {
      if (!active || fd < 0 || data.byteLength === 0) {
        return;
      }
      try {
        const written: number = fileIo.writeSync(fd, data);
        received += written;
        if (received >= nextLogBytes) {
          const pss: number = readPssKb();
          if (pss > pssPeak) {
            pssPeak = pss;
          }
          hilog.info(DOMAIN, TAG, '%{public}s', `NET_DL_PROGRESS received=${received} elapsedMs=${Date.now() - startedAt} pssKb=${pss}`);
          nextLogBytes += 4 * 1024 * 1024;
        }
        if (onProgress !== undefined) {
          onProgress(received, 0);
        }
        if (cancelAfterBytes > 0 && !cancelled && received >= cancelAfterBytes) {
          active = false;
          cancelled = true;
          hilog.info(DOMAIN, TAG, '%{public}s', `NET_DL_CANCEL_REQUEST received=${received} elapsedMs=${Date.now() - startedAt}`);
          request.destroy();
        }
      } catch (error) {
        active = false;
        errorCode = errorCodeOf(error as Object);
        errorMessage = errorMessageOf(error as Object);
        hilog.error(DOMAIN, TAG, '%{public}s', `NET_DL_WRITE_FAILED ${errorMessage}`);
      }
    });
    request.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
      // Progress events are frequent; the byte counter above is the source of truth.
    });
    statusCode = await request.requestInStream(url, options);
  } catch (error) {
    if (cancelled) {
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_DL_CANCEL_SETTLED code=${errorCodeOf(error as Object)} msg=${errorMessageOf(error as Object)}`);
    } else {
      errorCode = errorCodeOf(error as Object);
      errorMessage = errorMessageOf(error as Object);
    }
  } finally {
    active = false;
    if (fd >= 0) {
      try {
        fileIo.closeSync(fd);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
    try {
      request.off('dataReceive');
      request.off('dataReceiveProgress');
    } catch (offError) {
      // ignore listener cleanup failure
    }
    request.destroy();
  }
  const elapsedMs: number = Date.now() - startedAt;
  const pssAfter: number = readPssKb();
  if (pssAfter > pssPeak) {
    pssPeak = pssAfter;
  }
  const ok: boolean = !cancelled && errorCode === 0 && statusCode === 200 && received > 0;
  hilog.info(DOMAIN, TAG, '%{public}s',
    `NET_DL_DONE ok=${ok} cancelled=${cancelled} status=${statusCode} received=${received} elapsedMs=${elapsedMs} pssPeakKb=${pssPeak} err=${errorCode} msg=${errorMessage}`);
  return {
    ok: ok,
    cancelled: cancelled,
    statusCode: statusCode,
    receivedBytes: received,
    elapsedMs: elapsedMs,
    pssPeakKb: pssPeak,
    destPath: destPath,
    errorCode: errorCode,
    errorMessage: errorMessage
  };
}

/**
 * V1.1-05 PoC: chunked streaming upload of a sandbox file using sequential PUT
 * requests (offset/total query params), hashing the file on the fly with
 * SHA-256. cancelAfterBytes > 0 stops after that many bytes were sent.
 * On completion the server's accumulated received/sha256 are compared.
 */
export async function streamUploadChunked(baseUrl: string, sourcePath: string, chunkSize: number,
  cancelAfterBytes: number, onProgress?: NetProgressCallback): Promise<UploadPocResult> {
  const startedAt: number = Date.now();
  const id: string = `poc-${Date.now()}`;
  let sent: number = 0;
  let total: number = 0;
  let cancelled: boolean = false;
  let errorCode: number = 0;
  let errorMessage: string = '';
  let localSha: string = '';
  let serverReceived: number = 0;
  let serverSha: string = '';
  let fd: number = -1;
  try {
    fd = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY).fd;
    total = fileIo.statSync(fd).size;
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const buffer: ArrayBuffer = new ArrayBuffer(chunkSize);
    let offset: number = 0;
    while (offset < total) {
      const want: number = total - offset < chunkSize ? total - offset : chunkSize;
      const got: number = fileIo.readSync(fd, buffer, { length: want });
      if (got <= 0) {
        break;
      }
      const chunk: ArrayBuffer = got === chunkSize ? buffer : buffer.slice(0, got);
      md.updateSync({ data: new Uint8Array(chunk) });
      const url: string = `${baseUrl}/upload?id=${encodeURIComponent(id)}&offset=${offset}&total=${total}`;
      const header: Record<string, string> = { 'Content-Type': 'application/octet-stream' };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.PUT,
        header: header,
        extraData: chunk,
        connectTimeout: 10000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.STRING
      };
      const response: HttpTextResult = await httpText(url, options);
      if (response.errorCode !== 0) {
        errorCode = response.errorCode;
        errorMessage = response.errorMessage;
        break;
      }
      if (response.statusCode !== 200) {
        errorCode = response.statusCode;
        errorMessage = `upload status ${response.statusCode}: ${response.body}`;
        break;
      }
      sent += got;
      offset += got;
      if (onProgress !== undefined) {
        onProgress(sent, total);
      }
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_UL_PROGRESS offset=${offset} sent=${sent} total=${total} elapsedMs=${Date.now() - startedAt}`);
      if (cancelAfterBytes > 0 && sent >= cancelAfterBytes) {
        cancelled = true;
        hilog.info(DOMAIN, TAG, '%{public}s', `NET_UL_CANCEL sent=${sent} total=${total} elapsedMs=${Date.now() - startedAt}`);
        break;
      }
    }
    localSha = hexOf(md.digestSync().data);
    if (!cancelled && errorCode === 0 && sent === total) {
      const header: Record<string, string> = { 'Accept': 'application/json' };
      const resultResp: HttpTextResult = await httpText(`${baseUrl}/upload/result?id=${encodeURIComponent(id)}`,
        { method: http.RequestMethod.GET, header: header, connectTimeout: 10000, readTimeout: 30000, expectDataType: http.HttpDataType.STRING });
      if (resultResp.errorCode !== 0) {
        errorCode = resultResp.errorCode;
        errorMessage = resultResp.errorMessage;
      } else if (resultResp.statusCode !== 200) {
        errorCode = resultResp.statusCode;
        errorMessage = `upload result status ${resultResp.statusCode}: ${resultResp.body}`;
      } else {
        const parsed: UploadServerStatus = JSON.parse(resultResp.body) as UploadServerStatus;
        serverReceived = typeof parsed.received === 'number' ? parsed.received : 0;
        serverSha = typeof parsed.sha256 === 'string' ? parsed.sha256 : '';
      }
    }
  } catch (error) {
    errorCode = errorCodeOf(error as Object);
    errorMessage = errorMessageOf(error as Object);
  } finally {
    if (fd >= 0) {
      try {
        fileIo.closeSync(fd);
      } catch (closeError) {
        // ignore close failure while unwinding
      }
    }
  }
  const elapsedMs: number = Date.now() - startedAt;
  const hashMatched: boolean = !cancelled && localSha.length > 0 && localSha === serverSha && serverReceived === total;
  const ok: boolean = !cancelled && errorCode === 0 && sent === total && hashMatched;
  hilog.info(DOMAIN, TAG, '%{public}s',
    `NET_UL_DONE ok=${ok} cancelled=${cancelled} sent=${sent} total=${total} serverReceived=${serverReceived} elapsedMs=${elapsedMs} hashMatched=${hashMatched} localSha=${localSha} serverSha=${serverSha} err=${errorCode} msg=${errorMessage}`);
  return {
    ok: ok,
    cancelled: cancelled,
    sentBytes: sent,
    totalBytes: total,
    serverReceived: serverReceived,
    localSha256: localSha,
    serverSha256: serverSha,
    hashMatched: hashMatched,
    elapsedMs: elapsedMs,
    errorCode: errorCode,
    errorMessage: errorMessage
  };
}

/**
 * V1.1-05 PoC: opens a WebSocket, sends one text message and resolves when the
 * echo message arrives (or on error/close/8s timeout).
 */
export async function wsEcho(wsUrl: string, text: string): Promise<WsPocResult> {
  const startedAt: number = Date.now();
  const ws: webSocket.WebSocket = webSocket.createWebSocket();
  let connected: boolean = false;
  let receivedText: string = '';
  let errorCode: number = 0;
  let errorMessage: string = '';
  return await new Promise<WsPocResult>((resolve: (value: WsPocResult) => void) => {
    let settled: boolean = false;
    const finish = (ok: boolean): void => {
      if (settled) {
        return;
      }
      settled = true;
      try {
        ws.close();
      } catch (closeError) {
        // ignore close failure
      }
      const elapsedMs: number = Date.now() - startedAt;
      hilog.info(DOMAIN, TAG, '%{public}s',
        `NET_WS_DONE ok=${ok} connected=${connected} sent=${text} received=${receivedText} elapsedMs=${elapsedMs} err=${errorCode} msg=${errorMessage}`);
      resolve({
        ok: ok,
        connected: connected,
        sentText: text,
        receivedText: receivedText,
        elapsedMs: elapsedMs,
        errorCode: errorCode,
        errorMessage: errorMessage
      });
    };
    ws.on('open', (err: BusinessError, value: Object) => {
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_WS_OPEN err=${err ? err.code : 0}`);
      connected = true;
      ws.send(text).then((ok: boolean) => {
        hilog.info(DOMAIN, TAG, '%{public}s', `NET_WS_SEND ok=${ok} text=${text}`);
      }).catch((sendError: BusinessError) => {
        errorCode = typeof sendError.code === 'number' ? sendError.code : -1;
        errorMessage = typeof sendError.message === 'string' ? sendError.message : 'send failed';
        finish(false);
      });
    });
    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      receivedText = typeof value === 'string' ? value : '[binary]';
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_WS_MESSAGE received=${receivedText}`);
      finish(receivedText.length > 0);
    });
    ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_WS_CLOSE code=${value ? value.code : 0} reason=${value ? value.reason : ''}`);
      finish(receivedText.length > 0);
    });
    ws.on('error', (err: BusinessError) => {
      errorCode = err && typeof err.code === 'number' ? err.code : -1;
      errorMessage = err && typeof err.message === 'string' ? err.message : 'websocket error';
      hilog.error(DOMAIN, TAG, '%{public}s', `NET_WS_ERROR err=${errorCode} msg=${errorMessage}`);
      finish(false);
    });
    ws.connect(wsUrl).then((ok: boolean) => {
      hilog.info(DOMAIN, TAG, '%{public}s', `NET_WS_CONNECT ok=${ok} url=${wsUrl}`);
    }).catch((connectError: BusinessError) => {
      errorCode = typeof connectError.code === 'number' ? connectError.code : -1;
      errorMessage = typeof connectError.message === 'string' ? connectError.message : 'connect failed';
      hilog.error(DOMAIN, TAG, '%{public}s', `NET_WS_CONNECT_FAILED err=${errorCode} msg=${errorMessage}`);
      finish(false);
    });
    setTimeout(() => {
      if (!settled) {
        errorCode = -2;
        errorMessage = 'timeout waiting for echo';
        finish(false);
      }
    }, 8000);
  });
}

/**
 * V1.1-05 PoC: HTTPS GET with either the system CA store (caPath empty) or a
 * sandbox PEM file passed through HttpRequestOptions.caPath.
 */
export async function httpsGetText(url: string, caPath: string): Promise<HttpsPocResult> {
  const startedAt: number = Date.now();
  const request: http.HttpRequest = http.createHttp();
  let statusCode: number = 0;
  let body: string = '';
  let errorCode: number = 0;
  let errorMessage: string = '';
  try {
    const header: Record<string, string> = { 'Accept': 'application/json' };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 8000,
      readTimeout: 8000,
      expectDataType: http.HttpDataType.STRING
    };
    if (caPath.length > 0) {
      options.caPath = caPath;
    }
    const response: http.HttpResponse = await request.request(url, options);
    statusCode = response.responseCode;
    body = typeof response.result === 'string' ? response.result : '';
  } catch (error) {
    errorCode = errorCodeOf(error as Object);
    errorMessage = errorMessageOf(error as Object);
  } finally {
    request.destroy();
  }
  const elapsedMs: number = Date.now() - startedAt;
  const ok: boolean = errorCode === 0 && statusCode === 200;
  hilog.info(DOMAIN, TAG, '%{public}s',
    `NET_TLS_GET useCa=${caPath.length > 0} ok=${ok} status=${statusCode} elapsedMs=${elapsedMs} err=${errorCode} msg=${errorMessage} body=${body}`);
  return {
    ok: ok,
    statusCode: statusCode,
    body: body,
    elapsedMs: elapsedMs,
    errorCode: errorCode,
    errorMessage: errorMessage
  };
}

/** Downloads the test server's self-signed cert.pem over plain HTTP into the sandbox. */
export async function fetchCertToSandbox(baseUrl: string, destPath: string): Promise<CertFetchResult> {
  const request: http.HttpRequest = http.createHttp();
  try {
    const header: Record<string, string> = { 'Accept': 'application/x-pem-file' };
    const response: http.HttpResponse = await request.request(`${baseUrl}/cert.pem`, {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 8000,
      readTimeout: 8000,
      expectDataType: http.HttpDataType.STRING
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      return {
        ok: false,
        bytes: 0,
        destPath: destPath,
        errorCode: response.responseCode,
        errorMessage: 'unexpected status'
      };
    }
    const pem: string = response.result;
    const file: fileIo.File = fileIo.openSync(destPath,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, pem);
    } finally {
      fileIo.closeSync(file);
    }
    hilog.info(DOMAIN, TAG, '%{public}s', `NET_CERT_FETCH ok=true bytes=${pem.length} dest=${destPath}`);
    return { ok: pem.length > 0, bytes: pem.length, destPath: destPath, errorCode: 0, errorMessage: '' };
  } catch (error) {
    return {
      ok: false,
      bytes: 0,
      destPath: destPath,
      errorCode: errorCodeOf(error as Object),
      errorMessage: errorMessageOf(error as Object)
    };
  } finally {
    request.destroy();
  }
}
