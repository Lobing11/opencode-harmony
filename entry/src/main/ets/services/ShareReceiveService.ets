import { common, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { systemShare } from '@kit.ShareKit';
import { CopyResult, copyUriToSandbox, ensureDir, fileNameFromUri, safeFileName } from './FileImportService';

const DOMAIN: number = 0x0000;
const TAG: string = 'FilePickerPoc';

/** Action the system share panel uses when delivering shared content to a target app. */
export const SEND_DATA_ACTION: string = 'ohos.want.action.sendData';

export interface SharedFileInfo {
  index: number;
  utd: string;
  uri: string;
  title: string;
  label: string;
  hasContent: boolean;
  contentLength: number;
  copiedPath: string;
  sizeBytes: number;
  elapsedMs: number;
  sha256: string;
  hashMatched: boolean;
  error: string;
}

export interface ShareReceiveResult {
  receivedAt: number;
  action: string;
  type: string;
  recordCount: number;
  files: SharedFileInfo[];
  error: string;
}

export type SharePocListener = (result: ShareReceiveResult) => void;

let latestResult: ShareReceiveResult | undefined = undefined;
let pendingResult: ShareReceiveResult | undefined = undefined;
let listener: SharePocListener | undefined = undefined;

/** Returns the most recent share payload received by this process (PoC page display). */
export function getLatestShareResult(): ShareReceiveResult | undefined {
  return latestResult;
}

/**
 * Registers the single PoC UI listener. If a share payload arrived before the UI
 * came up (cold start), the pending payload is delivered immediately.
 */
export function registerSharePocListener(callback: SharePocListener): void {
  listener = callback;
  const pending: ShareReceiveResult | undefined = pendingResult;
  if (pending !== undefined) {
    pendingResult = undefined;
    callback(pending);
  }
}

export function unregisterSharePocListener(): void {
  listener = undefined;
}

function publishResult(result: ShareReceiveResult): void {
  latestResult = result;
  const callback: SharePocListener | undefined = listener;
  if (callback === undefined) {
    pendingResult = result;
    return;
  }
  callback(result);
}

function describeError(error: Object): string {
  const err: BusinessError = error as BusinessError;
  const code: number = typeof err.code === 'number' ? err.code : -1;
  const message: string = typeof err.message === 'string' ? err.message : String(error);
  return `error ${code}: ${message}`;
}

/**
 * V1.1-03 PoC: parses shared content from a UIAbility Want via Share Kit
 * (systemShare.getSharedData) and immediately streams every shared file URI
 * into the app sandbox. Non-file (text) records are recorded without copying.
 * Only acts on ohos.want.action.sendData; normal launches are ignored.
 */
export async function handleSharedWant(want: Want, context: common.Context): Promise<void> {
  const action: string = want.action ?? '';
  if (action !== SEND_DATA_ACTION) {
    return;
  }
  const receivedAt: number = Date.now();
  const wantType: string = want.type ?? '';
  hilog.info(DOMAIN, TAG, '%{public}s', `SHARE_WANT action=${action} type=${wantType}`);
  try {
    const data: systemShare.SharedData = await systemShare.getSharedData(want);
    const records: systemShare.SharedRecord[] = data.getRecords();
    hilog.info(DOMAIN, TAG, '%{public}s', `SHARE_PARSED count=${records.length}`);
    const inboxDir: string = context.filesDir + '/shared_inbox';
    ensureDir(inboxDir);
    const files: SharedFileInfo[] = [];
    let index: number = 0;
    while (index < records.length) {
      const record: systemShare.SharedRecord = records[index];
      const utd: string = record.utd ?? '';
      const uri: string = record.uri ?? '';
      const title: string = record.title ?? '';
      const label: string = record.label ?? '';
      const content: string = record.content ?? '';
      const info: SharedFileInfo = {
        index: index,
        utd: utd,
        uri: uri,
        title: title,
        label: label,
        hasContent: content.length > 0,
        contentLength: content.length,
        copiedPath: '',
        sizeBytes: 0,
        elapsedMs: 0,
        sha256: '',
        hashMatched: false,
        error: ''
      };
      if (uri.length > 0) {
        const uriName: string = fileNameFromUri(uri);
        const targetName: string = safeFileName(title.length > 0 ? title : uriName);
        const itemDir: string = `${inboxDir}/${receivedAt}_${index}`;
        ensureDir(itemDir);
        const destPath: string = `${itemDir}/${targetName}`;
        hilog.info(DOMAIN, TAG, '%{public}s',
          `SHARE_COPY_START index=${index} utd=${utd} title=${title} uri=${uri} dest=${destPath}`);
        try {
          const copy: CopyResult = await copyUriToSandbox(uri, destPath, 'share', undefined);
          info.copiedPath = copy.destPath;
          info.sizeBytes = copy.totalBytes;
          info.elapsedMs = copy.elapsedMs;
          info.sha256 = copy.sha256Dest;
          info.hashMatched = copy.hashMatched;
          hilog.info(DOMAIN, TAG, '%{public}s',
            `SHARE_COPY_DONE index=${index} utd=${utd} bytes=${copy.totalBytes} elapsedMs=${copy.elapsedMs} pssPeakKb=${copy.pssPeakKb} hashMatched=${copy.hashMatched} sha256=${copy.sha256Dest}`);
        } catch (error) {
          info.error = describeError(error as Object);
          hilog.error(DOMAIN, TAG, '%{public}s',
            `SHARE_COPY_FAILED index=${index} utd=${utd} ${info.error}`);
        }
      } else if (content.length > 0) {
        hilog.info(DOMAIN, TAG, '%{public}s',
          `SHARE_TEXT index=${index} utd=${utd} length=${content.length}`);
      } else {
        info.error = 'empty shared record';
        hilog.error(DOMAIN, TAG, '%{public}s', `SHARE_EMPTY index=${index} utd=${utd}`);
      }
      files.push(info);
      index += 1;
    }
    const result: ShareReceiveResult = {
      receivedAt: receivedAt,
      action: action,
      type: wantType,
      recordCount: records.length,
      files: files,
      error: ''
    };
    publishResult(result);
  } catch (error) {
    const detail: string = describeError(error as Object);
    hilog.error(DOMAIN, TAG, '%{public}s', `SHARE_FAILED action=${action} type=${wantType} ${detail}`);
    publishResult({
      receivedAt: receivedAt,
      action: action,
      type: wantType,
      recordCount: 0,
      files: [],
      error: detail
    });
  }
}
