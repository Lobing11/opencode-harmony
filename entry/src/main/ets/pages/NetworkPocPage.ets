// DEBUG-ONLY (V1.1 Sprint 1 PoC): not registered in HomePage.pageMap and tree-shaken from modules.abc.
// Re-enable for debugging by adding the page back to HomePage.pageMap and a dev-only entry; do not register in release entry points.
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  CertFetchResult,
  DownloadPocResult,
  HttpsPocResult,
  UploadPocResult,
  WsPocResult,
  fetchCertToSandbox,
  httpsGetText,
  streamDownload,
  streamUploadChunked,
  wsEcho
} from '../services/NetworkPocService';
import {
  SyntheticResult,
  createSyntheticFile,
  deleteFileIfExists,
  ensureDir,
  fileSizeOf
} from '../services/FileImportService';
import { formatBytes } from '../utils/FileSize';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkPoc';
const DOWNLOAD_BYTES: number = 50 * 1024 * 1024;
const DOWNLOAD_CANCEL_BYTES: number = 2 * 1024 * 1024;
const UPLOAD_BYTES: number = 30 * 1024 * 1024;
const UPLOAD_CHUNK_BYTES: number = 512 * 1024;
const UPLOAD_CANCEL_AFTER: number = 2 * 1024 * 1024;
const DOWNLOAD_QUERY: string = `?bytes=${DOWNLOAD_BYTES}&chunk=65536&interval=5`;

/**
 * V1.1-05 PoC page (temporary, reached from ServerConfigPage). Exercises the
 * Network Kit surface needed by the Bridge protocol against a local test server:
 * streaming download + cancel, chunked upload + cancel + SHA-256 verify,
 * WebSocket echo, and self-signed HTTPS with/without a sandbox CA (caPath).
 */
@ComponentV2
export struct NetworkPocPage {
  @Local hostText: string = '';
  @Local httpPortText: string = '4210';
  @Local httpsPortText: string = '4443';
  @Local isBusy: boolean = false;
  @Local logText: string = '';
  @Local statusText: string = '';
  @Local certPath: string = '';
  private context: common.Context | undefined = undefined;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext();
    this.appendLog(`PAGE_APPEAR hasContext=${this.context !== undefined}`);
  }

  private appendLog(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', `UI ${line}`);
    this.logText = this.logText + line + '\n';
  }

  private errorText(prefix: string, error: Object): void {
    this.appendLog(`${prefix} ${String(error)}`);
  }

  private fillLoopback(): void {
    this.hostText = '127.0.0.1';
    if (this.httpPortText.trim().length === 0) {
      this.httpPortText = '4210';
    }
    if (this.httpsPortText.trim().length === 0) {
      this.httpsPortText = '4443';
    }
    this.appendLog('LOOPBACK host=127.0.0.1 (hdc rport tcp:4210/4443)');
  }

  private hasTarget(): boolean {
    if (this.hostText.trim().length === 0) {
      this.appendLog('ERROR host is empty; enter server address or tap loopback');
      return false;
    }
    return true;
  }

  private baseHttp(): string {
    return `http://${this.hostText.trim()}:${this.httpPortText.trim()}`;
  }

  private baseHttps(): string {
    return `https://${this.hostText.trim()}:${this.httpsPortText.trim()}`;
  }

  private wsUrl(): string {
    return `ws://${this.hostText.trim()}:${this.httpPortText.trim()}/ws`;
  }

  private pocDir(): string {
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.appendLog('ERROR no context');
      return '';
    }
    const dir: string = context.filesDir + '/poc_net';
    ensureDir(dir);
    return dir;
  }

  private async runDownload(cancel: boolean): Promise<void> {
    if (this.isBusy || !this.hasTarget()) {
      return;
    }
    const dir: string = this.pocDir();
    if (dir.length === 0) {
      return;
    }
    this.isBusy = true;
    const dest: string = `${dir}/dl_${Date.now()}.bin`;
    try {
      deleteFileIfExists(dest);
      const cancelAfter: number = cancel ? DOWNLOAD_CANCEL_BYTES : 0;
      this.statusText = cancel ? '下载中（2MB 处取消）…' : '流式下载 50MB…';
      this.appendLog(`DL_START url=${this.baseHttp()}/download${DOWNLOAD_QUERY} cancelAfter=${cancelAfter}`);
      const result: DownloadPocResult = await streamDownload(`${this.baseHttp()}/download${DOWNLOAD_QUERY}`, dest, cancelAfter,
        (received: number, total: number): void => {
          this.statusText = `下载中 ${formatBytes(received)}`;
        });
      this.appendLog(`DL_RESULT ok=${result.ok} cancelled=${result.cancelled} status=${result.statusCode} received=${result.receivedBytes} fileSize=${fileSizeOf(dest)} elapsedMs=${result.elapsedMs} pssPeakKb=${result.pssPeakKb} err=${result.errorCode} msg=${result.errorMessage}`);
      this.statusText = `下载结束 ok=${result.ok} cancelled=${result.cancelled} ${formatBytes(result.receivedBytes)}`;
      deleteFileIfExists(dest);
    } catch (error) {
      this.errorText('DL_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async ensureUploadSource(dir: string): Promise<string | undefined> {
    const src: string = `${dir}/upload_src_30mb.bin`;
    if (fileSizeOf(src) === UPLOAD_BYTES) {
      return src;
    }
    this.appendLog(`UL_SRC_CREATE bytes=${UPLOAD_BYTES}`);
    const created: SyntheticResult = await createSyntheticFile(src, UPLOAD_BYTES, undefined);
    this.appendLog(`UL_SRC_READY path=${src} bytes=${created.totalBytes} sha256=${created.sha256}`);
    return src;
  }

  private async runUpload(cancel: boolean): Promise<void> {
    if (this.isBusy || !this.hasTarget()) {
      return;
    }
    const dir: string = this.pocDir();
    if (dir.length === 0) {
      return;
    }
    this.isBusy = true;
    try {
      const src: string | undefined = await this.ensureUploadSource(dir);
      if (src === undefined) {
        return;
      }
      const cancelAfter: number = cancel ? UPLOAD_CANCEL_AFTER : 0;
      this.statusText = cancel ? '上传中（约 2MB 处取消）…' : '分块上传 30MB…';
      this.appendLog(`UL_START url=${this.baseHttp()}/upload source=${src} chunk=${UPLOAD_CHUNK_BYTES} cancelAfter=${cancelAfter}`);
      const result: UploadPocResult = await streamUploadChunked(this.baseHttp(), src, UPLOAD_CHUNK_BYTES, cancelAfter,
        (sent: number, total: number): void => {
          this.statusText = `上传中 ${formatBytes(sent)} / ${formatBytes(total)}`;
        });
      this.appendLog(`UL_RESULT ok=${result.ok} cancelled=${result.cancelled} sent=${result.sentBytes} total=${result.totalBytes} serverReceived=${result.serverReceived} hashMatched=${result.hashMatched} elapsedMs=${result.elapsedMs} localSha=${result.localSha256} serverSha=${result.serverSha256} err=${result.errorCode} msg=${result.errorMessage}`);
      this.statusText = `上传结束 ok=${result.ok} cancelled=${result.cancelled} ${formatBytes(result.sentBytes)}`;
    } catch (error) {
      this.errorText('UL_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async runWs(): Promise<void> {
    if (this.isBusy || !this.hasTarget()) {
      return;
    }
    this.isBusy = true;
    try {
      const text: string = `poc-hello-${Date.now()}`;
      this.statusText = 'WebSocket 连接中…';
      this.appendLog(`WS_START url=${this.wsUrl()} text=${text}`);
      const result: WsPocResult = await wsEcho(this.wsUrl(), text);
      this.appendLog(`WS_RESULT ok=${result.ok} connected=${result.connected} sent=${result.sentText} received=${result.receivedText} elapsedMs=${result.elapsedMs} err=${result.errorCode} msg=${result.errorMessage}`);
      this.statusText = `WebSocket 结束 ok=${result.ok}`;
    } catch (error) {
      this.errorText('WS_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async runFetchCert(): Promise<void> {
    if (this.isBusy || !this.hasTarget()) {
      return;
    }
    const dir: string = this.pocDir();
    if (dir.length === 0) {
      return;
    }
    this.isBusy = true;
    try {
      const dest: string = `${dir}/server_ca.pem`;
      deleteFileIfExists(dest);
      this.statusText = '获取测试证书…';
      this.appendLog(`CERT_FETCH_START url=${this.baseHttp()}/cert.pem dest=${dest}`);
      const result: CertFetchResult = await fetchCertToSandbox(this.baseHttp(), dest);
      this.appendLog(`CERT_FETCH ok=${result.ok} bytes=${result.bytes} dest=${result.destPath} err=${result.errorCode} msg=${result.errorMessage}`);
      if (result.ok) {
        this.certPath = result.destPath;
        this.statusText = `已获取证书 ${result.bytes} 字节`;
      }
    } catch (error) {
      this.errorText('CERT_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  private async runHttps(withCa: boolean): Promise<void> {
    if (this.isBusy || !this.hasTarget()) {
      return;
    }
    if (withCa && this.certPath.length === 0) {
      this.appendLog('HTTPS_SKIP fetch test certificate first');
      return;
    }
    this.isBusy = true;
    try {
      const url: string = `${this.baseHttps()}/hello`;
      this.statusText = withCa ? 'HTTPS caPath 校验中…' : 'HTTPS 默认校验中…';
      this.appendLog(`HTTPS_START useCa=${withCa} url=${url}`);
      const result: HttpsPocResult = await httpsGetText(url, withCa ? this.certPath : '');
      this.appendLog(`HTTPS_RESULT useCa=${withCa} ok=${result.ok} status=${result.statusCode} elapsedMs=${result.elapsedMs} err=${result.errorCode} msg=${result.errorMessage} body=${result.body}`);
      this.statusText = withCa
        ? `HTTPS(caPath) ${result.ok ? '成功' : '失败'}`
        : `HTTPS(默认) ${result.ok ? '成功' : '失败'}`;
    } catch (error) {
      this.errorText('HTTPS_FAILED', error as Object);
    } finally {
      this.isBusy = false;
    }
  }

  @Builder
  actionButton(label: Resource, onTap: () => void) {
    Button(label)
      .type(ButtonType.Normal)
      .width('100%')
      .height(46)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.accent'))
      .backgroundColor($r('app.color.selected_background'))
      .borderRadius(12)
      .enabled(!this.isBusy)
      .onClick(() => {
        onTap();
      })
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 6 }) {
            Text($r('app.string.netpoc_title'))
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text($r('app.string.netpoc_subtitle'))
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            TextInput({ placeholder: $r('app.string.netpoc_host_placeholder'), text: this.hostText })
              .width('100%')
              .height(46)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_tertiary'))
              .backgroundColor($r('app.color.surface_muted'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_default') })
              .onChange((value: string) => {
                this.hostText = value;
              })
            Row({ space: 10 }) {
              Column({ space: 6 }) {
                Text($r('app.string.netpoc_http_port_label'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
                TextInput({ text: this.httpPortText })
                  .type(InputType.Number)
                  .width('100%')
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_default') })
                  .onChange((value: string) => {
                    this.httpPortText = value;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Column({ space: 6 }) {
                Text($r('app.string.netpoc_https_port_label'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
                TextInput({ text: this.httpsPortText })
                  .type(InputType.Number)
                  .width('100%')
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_default') })
                  .onChange((value: string) => {
                    this.httpsPortText = value;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Button($r('app.string.netpoc_fill_loopback'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.selected_background'))
            .borderRadius(12)
            .enabled(!this.isBusy)
            .onClick(() => {
              this.fillLoopback();
            })

          Column({ space: 6 }) {
            Text($r('app.string.netpoc_status_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            Text(this.statusText.length > 0 ? this.statusText : $r('app.string.netpoc_status_idle'))
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text(this.certPath.length > 0 ? `CA: ${this.certPath}` : 'CA: (not fetched)')
              .fontSize(11)
              .lineHeight(16)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(HorizontalAlign.Start)

          this.actionButton($r('app.string.netpoc_download'), () => {
            this.runDownload(false);
          })
          this.actionButton($r('app.string.netpoc_download_cancel'), () => {
            this.runDownload(true);
          })
          this.actionButton($r('app.string.netpoc_upload'), () => {
            this.runUpload(false);
          })
          this.actionButton($r('app.string.netpoc_upload_cancel'), () => {
            this.runUpload(true);
          })
          this.actionButton($r('app.string.netpoc_ws'), () => {
            this.runWs();
          })
          this.actionButton($r('app.string.netpoc_fetch_cert'), () => {
            this.runFetchCert();
          })
          this.actionButton($r('app.string.netpoc_https_default'), () => {
            this.runHttps(false);
          })
          this.actionButton($r('app.string.netpoc_https_ca'), () => {
            this.runHttps(true);
          })

          Column({ space: 6 }) {
            Text($r('app.string.netpoc_log_title'))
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
    .title($r('app.string.netpoc_title'))
  }
}
