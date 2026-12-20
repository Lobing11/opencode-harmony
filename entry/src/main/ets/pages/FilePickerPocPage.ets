// DEBUG-ONLY (V1.1 Sprint 1 PoC): not registered in HomePage.pageMap and tree-shaken from modules.abc.
// Re-enable for debugging by adding the page back to HomePage.pageMap and a dev-only entry; do not register in release entry points.
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  COPY_CHUNK_BYTES,
  CopyProgress,
  CopyResult,
  ProbeResult,
  SyntheticResult,
  copyPathToFile,
  copyUriToSandbox,
  createSyntheticFile,
  deleteFileIfExists,
  ensureDir,
  fileNameFromUri,
  fileSizeOf,
  probeUriAccess,
  safeFileName,
  writePathToUri
} from '../services/FileImportService';
import { ShareReceiveResult, SharedFileInfo, getLatestShareResult } from '../services/ShareReceiveService';
import {
  ContinuousTaskResult,
  NotificationEnableResult,
  ensureNotificationPermission,
  startDataTransferContinuousTask,
  stopDataTransferContinuousTask
} from '../services/BackgroundTaskService';
import { PocFileStore, PocPickedRecord } from '../storage/PocFileStore';
import { formatBytes, progressPercent } from '../utils/FileSize';

const DOMAIN: number = 0x0000;
const TAG: string = 'FilePickerPoc';
const SYNTHETIC_TOTAL_BYTES: number = 100 * 1024 * 1024;
const SAVE_TEST_BYTES: number = 2 * 1024 * 1024;

/**
 * V1.1-02 PoC page (temporary, reached from ServerConfigPage):
 * - DocumentViewPicker / PhotoViewPicker -> streaming copy into the sandbox
 * - 100MB synthetic file -> streaming copy with PSS sampling and SHA-256 check
 * - remembers the last picked URI so a later process launch can probe whether
 *   the picker grant survived backgrounding / force-stop
 * Every result is rendered on the page and mirrored to hilog tag FilePickerPoc.
 */
@ComponentV2
export struct FilePickerPocPage {
  @Local isBusy: boolean = false;
  @Local logText: string = '';
  @Local savedUri: string = '';
  @Local savedName: string = '';
  @Local savedKind: string = '';
  @Local probeState: number = 0;
  @Local probeBytes: number = 0;
  @Local probeErrCode: number = 0;
  @Local probeErrMsg: string = '';
  @Local percentValue: number = 0;
  @Local copiedBytes: number = 0;
  @Local totalBytes: number = 0;
  @Local shareText: string = '';
  @Local bgStatus: string = '';
  private bgRunning: boolean = false;
  private context: common.Context | undefined = undefined;
  private store: PocFileStore | undefined = undefined;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.store = new PocFileStore(context);
    }
    this.appendLog(`PAGE_APPEAR hasContext=${context !== undefined} chunkBytes=${COPY_CHUNK_BYTES}`);
    this.restoreSaved();
    this.refreshShareResult();
  }

  private refreshShareResult(): void {
    const latest: ShareReceiveResult | undefined = getLatestShareResult();
    if (latest === undefined) {
      this.shareText = '';
      return;
    }
    this.shareText = this.formatShareResult(latest);
    this.appendLog(`SHARE_UI records=${latest.recordCount} files=${latest.files.length} error=${latest.error}`);
  }

  private formatShareResult(result: ShareReceiveResult): string {
    const lines: string[] = [];
    lines.push(`receivedAt=${result.receivedAt} action=${result.action} type=${result.type} records=${result.recordCount}`);
    if (result.error.length > 0) {
      lines.push(`error=${result.error}`);
    }
    let index: number = 0;
    while (index < result.files.length) {
      const file: SharedFileInfo = result.files[index];
      let line: string = `[${file.index}] utd=${file.utd} title=${file.title} uri=${file.uri}`;
      if (file.copiedPath.length > 0) {
        line += ` | copied=${file.copiedPath} bytes=${file.sizeBytes} ms=${file.elapsedMs} hashMatched=${file.hashMatched} sha256=${file.sha256}`;
      }
      if (file.hasContent) {
        line += ` | textContent length=${file.contentLength}`;
      }
      if (file.error.length > 0) {
        line += ` | error=${file.error}`;
      }
      lines.push(line);
      index += 1;
    }
    return lines.join('\n');
  }

  private appendLog(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', line);
    this.logText = this.logText + line + '\n';
  }

  private logError(prefix: string, error: Object): void {
    const err: BusinessError = error as BusinessError;
    const code: number = typeof err.code === 'number' ? err.code : -1;
    const message: string = typeof err.message === 'string' ? err.message : String(error);
    this.appendLog(`${prefix} code=${code} message=${message}`);
  }

  private async restoreSaved(): Promise<void> {
    const store: PocFileStore | undefined = this.store;
    if (store === undefined) {
      return;
    }
    try {
      const record: PocPickedRecord = await store.loadPicked();
      this.savedUri = record.uri;
      this.savedName = record.name;
      this.savedKind = record.kind;
      this.appendLog(`RESTORE hasUri=${record.uri.length > 0} kind=${record.kind} name=${record.name}`);
      if (record.uri.length > 0) {
        this.probeStored('page_appear');
      }
    } catch (error) {
      this.logError('RESTORE_FAILED', error as Object);
    }
  }

  private probeStored(stage: string): void {
    const result: ProbeResult = probeUriAccess(this.savedUri);
    this.probeState = result.accessible ? 1 : 2;
    this.probeBytes = result.bytesRead;
    this.probeErrCode = result.errorCode;
    this.probeErrMsg = result.errorMessage;
    this.appendLog(`URI_PROBE stage=${stage} hasUri=${this.savedUri.length > 0} accessible=${result.accessible} bytesRead=${result.bytesRead} err=${result.errorCode} msg=${result.errorMessage}`);
  }

  private probeText(): ResourceStr {
    if (this.probeState === 0) {
      return $r('app.string.poc_probe_none');
    }
    if (this.probeState === 1) {
      return $r('app.string.poc_probe_ok', this.probeBytes.toString());
    }
    return $r('app.string.poc_probe_fail', this.probeErrCode.toString(), this.probeErrMsg);
  }

  private updateProgress(progress: CopyProgress): void {
    this.copiedBytes = progress.copiedBytes;
    this.totalBytes = progress.totalBytes;
    this.percentValue = progressPercent(progress.copiedBytes, progress.totalBytes);
  }

  private async savePicked(uri: string, name: string, kind: string): Promise<void> {
    const store: PocFileStore | undefined = this.store;
    if (store !== undefined) {
      try {
        await store.savePicked({ uri: uri, name: name, kind: kind });
      } catch (error) {
        this.logError('SAVE_URI_FAILED', error as Object);
      }
    }
    this.savedUri = uri;
    this.savedName = name;
    this.savedKind = kind;
    this.appendLog(`SAVED_URI kind=${kind} name=${name}`);
  }

  private async pickDocumentsAndCopy(): Promise<void> {
    if (this.isBusy) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return;
    }
    try {
      this.isBusy = true;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 3;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.select(options);
      this.appendLog(`DOC_PICK count=${uris.length}`);
      if (uris.length > 0) {
        await this.copyUris(uris, 'document');
      }
    } catch (error) {
      this.logError('DOC_PICK_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async pickPhotoAndCopy(): Promise<void> {
    if (this.isBusy) {
      return;
    }
    try {
      this.isBusy = true;
      const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result: photoAccessHelper.PhotoSelectResult = await photoPicker.select(options);
      const uris: string[] = result.photoUris;
      this.appendLog(`PHOTO_PICK count=${uris.length}`);
      if (uris.length > 0) {
        await this.copyUris(uris, 'photo');
      }
    } catch (error) {
      this.logError('PHOTO_PICK_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async pickAndRecordOnly(): Promise<void> {
    if (this.isBusy) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return;
    }
    try {
      this.isBusy = true;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.select(options);
      this.appendLog(`RECORD_PICK count=${uris.length}`);
      if (uris.length === 0) {
        return;
      }
      const uri: string = uris[0];
      const name: string = fileNameFromUri(uri);
      await this.savePicked(uri, name, 'record_only');
      this.probeStored('record_only_now');
    } catch (error) {
      this.logError('RECORD_ONLY_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async copyUris(uris: string[], kind: string): Promise<void> {
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      return;
    }
    const baseDir: string = context.filesDir + '/poc_imports';
    ensureDir(baseDir);
    let index: number = 0;
    while (index < uris.length) {
      const uri: string = uris[index];
      const name: string = fileNameFromUri(uri);
      const safeName: string = safeFileName(name);
      const destPath: string = `${baseDir}/${Date.now()}_${index}_${safeName}`;
      const label: string = `${kind}[${index}] ${name}`;
      await this.savePicked(uri, name, kind);
      this.probeStored('immediately_after_pick');
      this.appendLog(`COPY_START label=${label} uri=${uri} dest=${destPath}`);
      try {
        const result: CopyResult = await copyUriToSandbox(uri, destPath, label,
          (progress: CopyProgress): void => {
            this.updateProgress(progress);
          });
        this.appendLog(`COPY_DONE label=${label} bytes=${result.totalBytes} copied=${result.copiedBytes} elapsedMs=${result.elapsedMs} pssBeforeKb=${result.pssBeforeKb} pssPeakKb=${result.pssPeakKb} pssAfterKb=${result.pssAfterKb} hashMatched=${result.hashMatched} shaSrc=${result.sha256Source} shaDst=${result.sha256Dest}`);
        this.appendLog(`DEST_CHECK path=${result.destPath} size=${fileSizeOf(result.destPath)}`);
      } catch (error) {
        this.logError(`COPY_FAILED label=${label}`, error as Object);
      }
      index += 1;
    }
    this.percentValue = 0;
    this.copiedBytes = 0;
    this.totalBytes = 0;
  }

  private async clearSaved(): Promise<void> {
    const store: PocFileStore | undefined = this.store;
    if (store !== undefined) {
      try {
        await store.clearPicked();
      } catch (error) {
        this.logError('CLEAR_SAVED_FAILED', error as Object);
      }
    }
    this.savedUri = '';
    this.savedName = '';
    this.savedKind = '';
    this.probeState = 0;
    this.probeBytes = 0;
    this.probeErrCode = 0;
    this.probeErrMsg = '';
    this.appendLog('CLEARED_SAVED_URI');
  }

  private async runSynthetic(): Promise<void> {
    if (this.isBusy) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return;
    }
    try {
      this.isBusy = true;
      const dir: string = context.filesDir + '/poc_synthetic';
      ensureDir(dir);
      const srcPath: string = dir + '/synthetic_100mb.bin';
      const dstPath: string = dir + '/synthetic_100mb.copy.bin';
      deleteFileIfExists(srcPath);
      deleteFileIfExists(dstPath);
      this.appendLog(`SYNTHETIC_CREATE_START bytes=${SYNTHETIC_TOTAL_BYTES}`);
      const created: SyntheticResult = await createSyntheticFile(srcPath, SYNTHETIC_TOTAL_BYTES,
        (progress: CopyProgress): void => {
          this.updateProgress(progress);
        });
      this.appendLog(`SYNTHETIC_CREATE_DONE bytes=${created.totalBytes} fileSize=${fileSizeOf(created.path)} elapsedMs=${created.elapsedMs} pssBeforeKb=${created.pssBeforeKb} pssPeakKb=${created.pssPeakKb} pssAfterKb=${created.pssAfterKb} sha256=${created.sha256}`);
      this.appendLog(`SYNTHETIC_COPY_START src=${srcPath} dst=${dstPath}`);
      const copied: CopyResult = await copyPathToFile(srcPath, dstPath, 'synthetic_100mb.bin',
        (progress: CopyProgress): void => {
          this.updateProgress(progress);
        });
      this.appendLog(`SYNTHETIC_COPY_DONE bytes=${copied.totalBytes} copied=${copied.copiedBytes} destSize=${fileSizeOf(copied.destPath)} elapsedMs=${copied.elapsedMs} pssBeforeKb=${copied.pssBeforeKb} pssPeakKb=${copied.pssPeakKb} pssAfterKb=${copied.pssAfterKb} hashMatched=${copied.hashMatched} shaSrc=${copied.sha256Source} shaDst=${copied.sha256Dest}`);
      deleteFileIfExists(srcPath);
      deleteFileIfExists(dstPath);
      this.appendLog('SYNTHETIC_CLEANUP done');
    } catch (error) {
      this.logError('SYNTHETIC_FAILED', error as Object);
    } finally {
      this.isBusy = false;
      this.percentValue = 0;
      this.copiedBytes = 0;
      this.totalBytes = 0;
    }
  }

  /**
   * V1.1-03 PoC: create a 2MB sandbox file, let the user choose the save
   * location through DocumentViewPicker.save(), then stream the file into the
   * returned URI and verify SHA-256 by reading the destination back.
   */
  private async saveToFileManager(): Promise<void> {
    if (this.isBusy) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return;
    }
    this.isBusy = true;
    try {
      const dir: string = context.filesDir + '/poc_save';
      ensureDir(dir);
      const stamp: number = Date.now();
      const srcName: string = `poc_save_${stamp}.bin`;
      const srcPath: string = `${dir}/${srcName}`;
      deleteFileIfExists(srcPath);
      const created: SyntheticResult = await createSyntheticFile(srcPath, SAVE_TEST_BYTES, undefined);
      this.appendLog(`SAVE_SRC_CREATED name=${srcName} bytes=${created.totalBytes} fileSize=${fileSizeOf(srcPath)} sha256=${created.sha256}`);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [srcName];
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      let uris: string[] = [];
      try {
        uris = await documentPicker.save(options);
      } catch (error) {
        this.logError('SAVE_PICKER_FAILED', error as Object);
        return;
      }
      this.appendLog(`SAVE_PICKER count=${uris.length}`);
      if (uris.length === 0) {
        this.appendLog('SAVE_CANCELLED');
        return;
      }
      let index: number = 0;
      while (index < uris.length) {
        const uri: string = uris[index];
        this.appendLog(`SAVE_URI index=${index} uri=${uri}`);
        try {
          const saved: CopyResult = await writePathToUri(srcPath, uri, srcName,
            (progress: CopyProgress): void => {
              this.updateProgress(progress);
            });
          this.appendLog(`SAVE_DONE index=${index} uri=${saved.destPath} bytes=${saved.totalBytes} written=${saved.copiedBytes} elapsedMs=${saved.elapsedMs} pssPeakKb=${saved.pssPeakKb} hashMatched=${saved.hashMatched} shaSrc=${saved.sha256Source} shaDst=${saved.sha256Dest}`);
          if (!saved.hashMatched) {
            this.appendLog('SAVE_HASH_MISMATCH');
          }
        } catch (error) {
          this.logError(`SAVE_FAILED index=${index}`, error as Object);
        }
        index += 1;
      }
    } catch (error) {
      this.logError('SAVE_FLOW_FAILED', error as Object);
    } finally {
      this.isBusy = false;
      this.percentValue = 0;
      this.copiedBytes = 0;
      this.totalBytes = 0;
    }
  }

  /**
   * V1.1-04 PoC: writes a 256KB chunk to the sandbox once per second for the
   * given duration and logs BG_TICK with wall-clock elapsed time. With
   * continuousTask=true it first ensures notification permission and requests a
   * DATA_TRANSFER continuous task; with false it only runs the in-process loop
   * as the control group. If the task cannot be started, it logs the failure
   * and falls back to the same foreground-only loop.
   */
  private async runBackgroundDemo(useContinuousTask: boolean, durationSeconds: number): Promise<void> {
    if (this.bgRunning) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return;
    }
    const uiContext: common.UIAbilityContext = context as common.UIAbilityContext;
    const mode: string = useContinuousTask ? 'continuous' : 'foregroundOnly';
    this.bgRunning = true;
    let taskStarted: boolean = false;
    const startedAt: number = Date.now();
    try {
      if (useContinuousTask) {
        const notification: NotificationEnableResult = await ensureNotificationPermission(uiContext);
        this.appendLog(`BG_NOTIF_PERM before=${notification.enabledBefore} after=${notification.enabledAfter} err=${notification.errorCode} msg=${notification.errorMessage}`);
        if (notification.enabledAfter) {
          const task: ContinuousTaskResult = await startDataTransferContinuousTask(uiContext);
          taskStarted = task.started;
          this.appendLog(`BG_TASK_START started=${task.started} err=${task.errorCode} msg=${task.errorMessage}`);
          if (!task.started) {
            this.appendLog('BG_FALLBACK foregroundOnly (continuous task start failed)');
          }
        } else {
          this.appendLog('BG_FALLBACK foregroundOnly (notification permission disabled)');
        }
      } else {
        this.appendLog('BG_TASK_START skipped mode=foregroundOnly');
      }
      const dir: string = context.filesDir + '/poc_bg';
      ensureDir(dir);
      const filePath: string = `${dir}/bg_${mode}_${startedAt}.bin`;
      deleteFileIfExists(filePath);
      const file: fileIo.File = fileIo.openSync(filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const chunk: ArrayBuffer = new ArrayBuffer(256 * 1024);
      const pattern: Uint8Array = new Uint8Array(chunk);
      let p: number = 0;
      while (p < pattern.length) {
        pattern[p] = (p * 13 + 5) & 0xff;
        p += 1;
      }
      let tick: number = 0;
      let totalBytes: number = 0;
      try {
        while (tick < durationSeconds) {
          const written: number = fileIo.writeSync(file.fd, chunk);
          totalBytes += written;
          tick += 1;
          const elapsedMs: number = Date.now() - startedAt;
          this.appendLog(`BG_TICK mode=${mode} task=${taskStarted} tick=${tick}/${durationSeconds} elapsedMs=${elapsedMs} bytes=${totalBytes} fileSize=${fileSizeOf(filePath)}`);
          this.bgStatus = `运行中 · ${mode} · tick ${tick}/${durationSeconds} · ${formatBytes(totalBytes)} · ${Math.round(elapsedMs / 1000)}s`;
          await new Promise<void>((resolve: () => void) => {
            setTimeout(() => {
              resolve();
            }, 1000);
          });
        }
      } finally {
        fileIo.closeSync(file);
      }
      const doneElapsed: number = Date.now() - startedAt;
      this.appendLog(`BG_LOOP_DONE mode=${mode} task=${taskStarted} ticks=${tick} elapsedMs=${doneElapsed} bytes=${totalBytes} fileSize=${fileSizeOf(filePath)} extraMs=${doneElapsed - durationSeconds * 1000}`);
      this.bgStatus = `完成 · ${mode} · ticks ${tick}/${durationSeconds} · ${formatBytes(totalBytes)} · ${Math.round(doneElapsed / 1000)}s`;
    } catch (error) {
      this.logError(`BG_DEMO_FAILED mode=${mode}`, error as Object);
    } finally {
      if (taskStarted) {
        try {
          await stopDataTransferContinuousTask(uiContext);
          this.appendLog('BG_TASK_STOPPED');
        } catch (error) {
          this.logError('BG_TASK_STOP_FAILED', error as Object);
        }
      }
      this.bgRunning = false;
    }
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 6 }) {
            Text($r('app.string.poc_title'))
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text($r('app.string.poc_subtitle'))
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text($r('app.string.poc_saved_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            if (this.savedUri.length > 0) {
              Text(this.savedUri)
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.savedName.length > 0) {
                Text($r('app.string.poc_saved_name', this.savedName, this.savedKind))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }
            } else {
              Text($r('app.string.poc_saved_none'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
            Text($r('app.string.poc_probe_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
              .margin({ top: 6 })
            Text(this.probeText())
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text($r('app.string.poc_share_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            if (this.shareText.length > 0) {
              Text(this.shareText)
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
                .copyOption(CopyOptions.LocalDevice)
            } else {
              Text($r('app.string.poc_share_none'))
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(HorizontalAlign.Start)

          Button($r('app.string.poc_select_document'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.pickDocumentsAndCopy();
            })

          Button($r('app.string.poc_select_photo'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.pickPhotoAndCopy();
            })

          Button($r('app.string.poc_record_only'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.pickAndRecordOnly();
            })

          Button($r('app.string.poc_probe_now'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.probeStored('manual_probe');
            })

          Button($r('app.string.poc_run_synthetic'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.runSynthetic();
            })

          Button($r('app.string.poc_save_button'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.saveToFileManager();
            })

          Column({ space: 6 }) {
            Text($r('app.string.poc_bg_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            if (this.bgStatus.length > 0) {
              Text(this.bgStatus)
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
            } else {
              Text($r('app.string.poc_bg_none'))
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(HorizontalAlign.Start)

          Button($r('app.string.poc_bg_continuous'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy && !this.bgRunning)
            .onClick(() => {
              this.runBackgroundDemo(true, 60);
            })

          Button($r('app.string.poc_bg_plain'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy && !this.bgRunning)
            .onClick(() => {
              this.runBackgroundDemo(false, 30);
            })

          Button($r('app.string.poc_clear_saved'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_secondary'))
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: $r('app.color.border_default') })
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.clearSaved();
            })

          if (this.totalBytes > 0) {
            Column({ space: 8 }) {
              Progress({ value: this.percentValue, total: 100, type: ProgressType.Linear })
                .width('100%')
                .color($r('app.color.accent'))
              Text($r('app.string.poc_progress_format', formatBytes(this.copiedBytes),
                formatBytes(this.totalBytes), this.percentValue.toString() + '%'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(14)
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: $r('app.color.border_default') })
          }

          Column({ space: 6 }) {
            Text($r('app.string.poc_log_title'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            Text(this.logText)
              .fontSize(11)
              .lineHeight(16)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.surface_muted'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 20, bottom: 32 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .backgroundColor($r('app.color.page_background'))
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .title($r('app.string.poc_title'))
  }
}
