import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { AddressIssue, PortIssue, validateAddress, validatePortText } from '../network/ServerAddress';
import { BridgeClient } from '../network/BridgeClient';
import {
  InspectOutcome,
  PairingFlow,
  PairingOutcome,
  PairingQrPayload,
  PendingPairing,
  parsePairingQrPayload
} from '../services/PairingFlow';
import { AssetDeviceTokenStore } from '../storage/AssetDeviceTokenStore';
import { BridgeCertStore } from '../storage/BridgeCertStore';
import { DevicePreferences } from '../storage/DevicePreferences';
import { DeviceStore } from '../store/DeviceStore';
import { formatFingerprintHex } from '../utils/CertFingerprint';

export interface PairingParams {
  initialMode?: string;
}

enum PairingStep {
  Scan = 'scan',
  Manual = 'manual',
  Connecting = 'connecting',
  Fingerprint = 'fingerprint',
  Verifying = 'verifying',
  Success = 'success'
}

const PAIRING_CLIENT_NAME: string = 'OpenCode Harmony 手机';
const DEFAULT_BRIDGE_PORT_TEXT: string = '4098';

@ComponentV2
export struct PairingPage {
  @Local step: PairingStep = PairingStep.Scan;
  @Local addressText: string = '';
  @Local portText: string = DEFAULT_BRIDGE_PORT_TEXT;
  @Local codeText: string = '';
  @Local addressTouched: boolean = false;
  @Local portTouched: boolean = false;
  @Local codeTouched: boolean = false;
  @Local errorCode: string = '';
  @Local errorMessage: string = '';
  @Local errorAttempts: number = -1;
  @Local pendingAddress: string = '';
  @Local pendingFingerprint: string = '';
  @Local scanBusy: boolean = false;
  @Local scanUnavailable: boolean = false;
  @Local successName: string = '';
  @Local successAddress: string = '';
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private flow: PairingFlow | undefined = undefined;
  private pending: PendingPairing | undefined = undefined;
  private qrPayload: PairingQrPayload | undefined = undefined;
  private activeCode: string = '';
  private fromScan: boolean = false;
  private isReady: boolean = false;
  private isShown: boolean = false;
  private hasAutoScanned: boolean = false;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      const store: DeviceStore = new DeviceStore(new DevicePreferences(context), new AssetDeviceTokenStore());
      const certStore: BridgeCertStore = new BridgeCertStore(context);
      this.flow = new PairingFlow(new BridgeClient(), certStore, store);
    }
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: PairingParams | undefined = ctx.pathInfo.param as PairingParams | undefined;
    if (params !== undefined && params !== null && typeof params.initialMode === 'string' && params.initialMode === 'manual') {
      this.step = PairingStep.Manual;
    }
    this.isReady = true;
    if (this.isShown) {
      this.maybeStartScan();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.maybeStartScan();
    }
  }

  private maybeStartScan(): void {
    if (this.step === PairingStep.Scan && !this.hasAutoScanned && !this.scanBusy) {
      this.hasAutoScanned = true;
      this.startScan();
    }
  }

  private async startScan(): Promise<void> {
    if (this.scanBusy) {
      return;
    }
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      this.scanUnavailable = true;
      return;
    }
    this.scanBusy = true;
    this.scanUnavailable = false;
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: true
      };
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, options);
      this.scanBusy = false;
      const payload: PairingQrPayload | undefined = parsePairingQrPayload(result.originalValue);
      if (payload === undefined) {
        this.toast($r('app.string.pairing_invalid_qr'));
        return;
      }
      await this.startQrPairing(payload);
    } catch (error) {
      this.scanBusy = false;
      const err: BusinessError = error as BusinessError;
      const message: string = typeof err.message === 'string' ? err.message.toLowerCase() : '';
      const code: number = typeof err.code === 'number' ? err.code : 0;
      const canceled: boolean = message.indexOf('cancel') >= 0 || code === 1000500002 || code === 201;
      if (!canceled) {
        this.scanUnavailable = true;
      }
    }
  }

  private async startQrPairing(payload: PairingQrPayload): Promise<void> {
    const flow: PairingFlow | undefined = this.flow;
    this.qrPayload = payload;
    this.fromScan = true;
    this.addressText = payload.host;
    this.portText = payload.port.toString();
    this.codeText = payload.code;
    this.activeCode = payload.code;
    this.pendingAddress = payload.host + ':' + payload.port.toString();
    this.pendingFingerprint = payload.fingerprint;
    this.clearError();
    this.step = PairingStep.Verifying;
    if (flow === undefined) {
      this.setError('unknown', '', -1);
      return;
    }
    const inspect: InspectOutcome = await flow.inspect(payload.host, payload.port);
    if (!inspect.ok || inspect.pending === undefined) {
      this.setError(this.normalizeCode(inspect.errorCode), inspect.message, -1);
      return;
    }
    if (inspect.pending.fingerprint !== payload.fingerprint) {
      this.setError('fingerprint_mismatch', '', -1);
      return;
    }
    this.pending = inspect.pending;
    await this.completePairing(payload.fingerprint);
  }

  private async submitManual(): Promise<void> {
    this.addressTouched = true;
    this.portTouched = true;
    this.codeTouched = true;
    if (!this.isManualValid()) {
      this.clearError();
      return;
    }
    const flow: PairingFlow | undefined = this.flow;
    const host: string = this.addressText.trim();
    const port: number = Number.parseInt(this.portText.trim(), 10);
    const code: string = this.codeText.trim();
    this.fromScan = false;
    this.qrPayload = undefined;
    this.activeCode = code;
    this.pendingAddress = host + ':' + port.toString();
    this.clearError();
    this.step = PairingStep.Connecting;
    if (flow === undefined) {
      this.step = PairingStep.Manual;
      this.setError('unknown', '', -1);
      return;
    }
    const inspect: InspectOutcome = await flow.inspect(host, port);
    if (!inspect.ok || inspect.pending === undefined) {
      this.step = PairingStep.Manual;
      this.setError(this.normalizeCode(inspect.errorCode), inspect.message, -1);
      return;
    }
    this.pending = inspect.pending;
    this.pendingFingerprint = inspect.pending.fingerprint;
    this.pendingAddress = host + ':' + port.toString();
    this.step = PairingStep.Fingerprint;
  }

  private async confirmFingerprint(): Promise<void> {
    if (this.pending === undefined) {
      this.returnToModify();
      return;
    }
    this.clearError();
    this.step = PairingStep.Verifying;
    await this.completePairing(this.pendingFingerprint);
  }

  private cancelFingerprint(): void {
    this.clearError();
    this.pending = undefined;
    this.pendingFingerprint = '';
    this.step = PairingStep.Manual;
  }

  private async completePairing(expectedFingerprint: string): Promise<void> {
    const flow: PairingFlow | undefined = this.flow;
    const pending: PendingPairing | undefined = this.pending;
    if (flow === undefined || pending === undefined) {
      this.setError('unknown', '', -1);
      return;
    }
    const outcome: PairingOutcome = await flow.complete(pending, this.activeCode, PAIRING_CLIENT_NAME, expectedFingerprint);
    if (outcome.ok && outcome.device !== undefined) {
      this.clearError();
      this.successName = outcome.device.name;
      this.successAddress = outcome.device.host + ':' + outcome.device.port.toString();
      this.activeCode = '';
      this.pending = undefined;
      this.step = PairingStep.Success;
      return;
    }
    const code: string = this.normalizeCode(outcome.errorCode);
    if (code === 'pairing_code_invalid' || code === 'pairing_code_expired' || code === 'pairing_code_used'
      || code === 'pairing_not_active' || code === 'pairing_too_many_attempts') {
      this.codeText = '';
      this.codeTouched = false;
      this.step = PairingStep.Manual;
      this.pending = undefined;
      this.setError(code, outcome.message, outcome.attemptsRemaining);
      return;
    }
    if (code === 'fingerprint_mismatch') {
      this.step = PairingStep.Manual;
      this.pending = undefined;
      this.setError(code, outcome.message, -1);
      return;
    }
    this.setError(code, outcome.message, outcome.attemptsRemaining);
  }

  private normalizeCode(code: string): string {
    if (code === 'tls_error' || code === 'pairing_tls_error') {
      return 'fingerprint_mismatch';
    }
    if (code.length === 0) {
      return 'unknown';
    }
    return code;
  }

  private setError(code: string, message: string, attempts: number): void {
    this.errorCode = code;
    this.errorMessage = message;
    this.errorAttempts = attempts;
  }

  private clearError(): void {
    this.errorCode = '';
    this.errorMessage = '';
    this.errorAttempts = -1;
  }

  private isRetryableError(): boolean {
    const code: string = this.errorCode;
    return code === 'connection' || code === 'timeout' || code === 'unknown' || code === 'device_limit_reached'
      || code === 'forbidden' || code === 'permission_denied';
  }

  private async retryCurrent(): Promise<void> {
    this.clearError();
    if (this.fromScan && this.qrPayload !== undefined) {
      await this.startQrPairing(this.qrPayload);
      return;
    }
    if (this.step === PairingStep.Verifying && this.pending !== undefined) {
      await this.completePairing(this.pendingFingerprint);
      return;
    }
    this.step = PairingStep.Manual;
    await this.submitManual();
  }

  private returnToModify(): void {
    this.clearError();
    this.pending = undefined;
    this.qrPayload = undefined;
    this.fromScan = false;
    this.activeCode = '';
    this.step = PairingStep.Manual;
  }

  private onTabTap(tab: string): void {
    if (this.step === PairingStep.Connecting || this.step === PairingStep.Verifying
      || this.step === PairingStep.Fingerprint || this.step === PairingStep.Success) {
      return;
    }
    this.clearError();
    if (tab === 'manual') {
      this.step = PairingStep.Manual;
    } else {
      this.step = PairingStep.Scan;
    }
  }

  private manualEntry(): void {
    this.clearError();
    this.step = PairingStep.Manual;
  }

  private finish(): void {
    this.pathStack.pop();
  }

  private addressIssue(): AddressIssue {
    return validateAddress(this.addressText);
  }

  private portIssue(): PortIssue {
    return validatePortText(this.portText);
  }

  private isCodeFormatValid(): boolean {
    return /^[0-9]{6}$/.test(this.codeText.trim());
  }

  private isManualValid(): boolean {
    return this.addressIssue() === AddressIssue.None && this.portIssue() === PortIssue.None && this.isCodeFormatValid();
  }

  private shouldShowAddressError(): boolean {
    return this.addressTouched && this.addressIssue() !== AddressIssue.None;
  }

  private shouldShowPortError(): boolean {
    return this.portTouched && this.portIssue() !== PortIssue.None;
  }

  private shouldShowCodeError(): boolean {
    return this.codeTouched && !this.isCodeFormatValid();
  }

  private addressErrorText(): Resource {
    switch (this.addressIssue()) {
      case AddressIssue.Empty:
        return $r('app.string.error_address_empty');
      case AddressIssue.Ipv6Unsupported:
        return $r('app.string.error_address_ipv6');
      case AddressIssue.HasScheme:
        return $r('app.string.error_address_scheme');
      case AddressIssue.ContainsPort:
        return $r('app.string.error_address_has_port');
      default:
        return $r('app.string.error_address_invalid');
    }
  }

  private portErrorText(): Resource {
    switch (this.portIssue()) {
      case PortIssue.Empty:
        return $r('app.string.error_port_empty');
      case PortIssue.NotANumber:
        return $r('app.string.error_port_not_number');
      default:
        return $r('app.string.error_port_out_of_range');
    }
  }

  private errorTitleText(): Resource {
    switch (this.errorCode) {
      case 'connection':
        return $r('app.string.pairing_error_connection');
      case 'timeout':
        return $r('app.string.pairing_error_timeout');
      case 'fingerprint_mismatch':
        return $r('app.string.pairing_error_fingerprint');
      case 'pairing_code_invalid':
        if (this.errorAttempts >= 0) {
          return $r('app.string.pairing_error_code_invalid_attempts', this.errorAttempts.toString());
        }
        return $r('app.string.pairing_error_code_invalid');
      case 'pairing_code_expired':
        return $r('app.string.pairing_error_code_expired');
      case 'pairing_code_used':
        return $r('app.string.pairing_error_code_used');
      case 'pairing_not_active':
        return $r('app.string.pairing_error_not_active');
      case 'pairing_too_many_attempts':
        return $r('app.string.pairing_error_too_many_attempts');
      case 'device_limit_reached':
        return $r('app.string.pairing_error_device_limit');
      case 'forbidden':
      case 'permission_denied':
        if (this.errorMessage.trim().length > 0) {
          return $r('app.string.pairing_error_rejected', this.errorMessage.trim());
        }
        return $r('app.string.pairing_error_rejected_generic');
      case 'protocol_error':
        return $r('app.string.pairing_error_protocol');
      case 'invalid_argument':
        return $r('app.string.pairing_error_invalid_argument');
      default:
        return $r('app.string.pairing_error_unknown');
    }
  }

  private pageTitle(): Resource {
    if (this.step === PairingStep.Fingerprint) {
      return $r('app.string.pairing_fingerprint_title');
    }
    return $r('app.string.pairing_title');
  }

  private scanButtonText(): Resource {
    if (this.scanBusy) {
      return $r('app.string.pairing_scanning');
    }
    return this.hasAutoScanned ? $r('app.string.pairing_scan_again') : $r('app.string.pairing_scan_button');
  }

  private toast(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  @Builder
  modeTabs() {
    Row() {
      Row() {
        Text($r('app.string.pairing_mode_scan'))
          .fontSize(14)
          .fontWeight(this.step === PairingStep.Scan ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.step === PairingStep.Scan ? $r('app.color.accent') : $r('app.color.text_secondary'))
      }
      .layoutWeight(1)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.step === PairingStep.Scan ? $r('app.color.selected_background') : Color.Transparent)
      .onClick(() => {
        this.onTabTap('scan');
      })

      Row() {
        Text($r('app.string.pairing_mode_manual'))
          .fontSize(14)
          .fontWeight(this.step === PairingStep.Manual ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.step === PairingStep.Manual ? $r('app.color.accent') : $r('app.color.text_secondary'))
      }
      .layoutWeight(1)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.step === PairingStep.Manual ? $r('app.color.selected_background') : Color.Transparent)
      .onClick(() => {
        this.onTabTap('manual');
      })
    }
    .width('100%')
    .padding(4)
    .borderRadius(14)
    .backgroundColor($r('app.color.input_background'))
    .border({ width: 1, color: $r('app.color.border_default') })
  }

  @Builder
  errorCard() {
    Column({ space: 12 }) {
      Text(this.errorTitleText())
        .fontSize(14)
        .lineHeight(21)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.error_text'))
        .width('100%')
      if (this.errorCode === 'protocol_error') {
        Button($r('app.string.pairing_back'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(42)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .borderRadius(10)
          .onClick(() => {
            this.finish();
          })
      } else if (this.isRetryableError()) {
        Row({ space: 10 }) {
          Button($r('app.string.pairing_retry'))
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(10)
            .onClick(() => {
              this.retryCurrent();
            })
          Button($r('app.string.pairing_back_modify'))
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: $r('app.color.border_default') })
            .borderRadius(10)
            .onClick(() => {
              this.returnToModify();
            })
        }
        .width('100%')
      } else {
        Button($r('app.string.pairing_back_modify'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(42)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .borderRadius(10)
          .onClick(() => {
            this.returnToModify();
          })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(14)
    .backgroundColor($r('app.color.error_background'))
  }

  @Builder
  scanContent() {
    Column({ space: 16 }) {
      Column({ space: 8 }) {
        Text($r('app.string.pairing_scan_hint'))
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .padding({ left: 20, right: 20 })
      }
      .width('100%')
      .height(200)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .borderRadius(16)
      .border({ width: 1, color: $r('app.color.border_default'), style: BorderStyle.Dashed })
      .backgroundColor($r('app.color.surface_muted'))

      Text($r('app.string.pairing_scan_hint'))
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)

      Button(this.scanButtonText())
        .type(ButtonType.Normal)
        .width('86%')
        .height(48)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_accent_text'))
        .backgroundColor($r('app.color.accent'))
        .borderRadius(12)
        .enabled(!this.scanBusy)
        .opacity(this.scanBusy ? 0.6 : 1)
        .onClick(() => {
          this.startScan();
        })

      if (this.scanUnavailable) {
        Text($r('app.string.pairing_scan_failed'))
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .textAlign(TextAlign.Center)
      }

      Button($r('app.string.pairing_manual_entry'))
        .type(ButtonType.Normal)
        .height(40)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.accent'))
        .backgroundColor(Color.Transparent)
        .padding({ left: 12, right: 12 })
        .onClick(() => {
          this.manualEntry();
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }

  @Builder
  manualContent() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.errorCode.length > 0) {
          this.errorCard()
        }

        Column({ space: 6 }) {
          Text($r('app.string.pairing_address_label'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.addressText, placeholder: $r('app.string.pairing_address_placeholder') })
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: this.shouldShowAddressError() ? $r('app.color.error_text') : $r('app.color.border_default') })
            .borderRadius(10)
            .onChange((value: string) => {
              this.addressText = value;
              this.addressTouched = true;
            })
          if (this.shouldShowAddressError()) {
            Text(this.addressErrorText())
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
          }
        }
        .width('100%')

        Column({ space: 6 }) {
          Text($r('app.string.pairing_port_label'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.portText, placeholder: $r('app.string.pairing_port_placeholder') })
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: this.shouldShowPortError() ? $r('app.color.error_text') : $r('app.color.border_default') })
            .borderRadius(10)
            .type(InputType.Number)
            .maxLength(5)
            .onChange((value: string) => {
              this.portText = value;
              this.portTouched = true;
            })
          if (this.shouldShowPortError()) {
            Text(this.portErrorText())
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
          }
        }
        .width('100%')

        Column({ space: 6 }) {
          Text($r('app.string.pairing_code_label'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.codeText, placeholder: $r('app.string.pairing_code_placeholder') })
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: this.shouldShowCodeError() ? $r('app.color.error_text') : $r('app.color.border_default') })
            .borderRadius(10)
            .type(InputType.Number)
            .maxLength(6)
            .onChange((value: string) => {
              let digits: string = '';
              let index: number = 0;
              while (index < value.length) {
                const code: number = value.charCodeAt(index);
                if (code >= 48 && code <= 57 && digits.length < 6) {
                  digits += value.charAt(index);
                }
                index += 1;
              }
              this.codeText = digits;
              this.codeTouched = true;
            })
          if (this.shouldShowCodeError()) {
            Text($r('app.string.pairing_error_code_format'))
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
          } else {
            Text($r('app.string.pairing_code_hint'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }
        }
        .width('100%')

        Button($r('app.string.pairing_connect_button'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_accent_text'))
          .backgroundColor($r('app.color.accent'))
          .borderRadius(12)
          .enabled(this.isManualValid())
          .opacity(this.isManualValid() ? 1 : 0.4)
          .onClick(() => {
            this.submitManual();
          })
          .margin({ top: 4 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
  }

  @Builder
  connectingContent() {
    Column({ space: 16 }) {
      LoadingProgress()
        .width(38)
        .height(38)
        .color($r('app.color.accent'))
      Text($r('app.string.pairing_connecting'))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text(this.pendingAddress)
        .fontSize(14)
        .fontColor($r('app.color.text_secondary'))
      Text($r('app.string.pairing_verifying_timeout'))
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24 })
  }

  @Builder
  fingerprintContent() {
    Column({ space: 16 }) {
      Column({ space: 4 }) {
        Text($r('app.string.pairing_fingerprint_connecting'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        Text(this.pendingAddress)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Column({ space: 8 }) {
        Text($r('app.string.pairing_fingerprint_label'))
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Text(formatFingerprintHex(this.pendingFingerprint))
          .fontSize(14)
          .lineHeight(22)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .wordBreak(WordBreak.BREAK_ALL)
      }
      .width('100%')
      .padding(16)
      .borderRadius(14)
      .backgroundColor($r('app.color.input_background'))
      .border({ width: 1, color: $r('app.color.border_default') })

      Text($r('app.string.pairing_fingerprint_hint'))
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      Row({ space: 12 }) {
        Button($r('app.string.pairing_cancel'))
          .type(ButtonType.Normal)
          .layoutWeight(1)
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .borderRadius(12)
          .onClick(() => {
            this.cancelFingerprint();
          })
        Button($r('app.string.pairing_fingerprint_confirm'))
          .type(ButtonType.Normal)
          .layoutWeight(1)
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_accent_text'))
          .backgroundColor($r('app.color.accent'))
          .borderRadius(12)
          .onClick(() => {
            this.confirmFingerprint();
          })
      }
      .width('100%')
      .margin({ top: 4 })
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 20, right: 20, top: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  verifyingContent() {
    Column({ space: 16 }) {
      if (this.errorCode.length > 0) {
        this.errorCard()
      } else {
        LoadingProgress()
          .width(38)
          .height(38)
          .color($r('app.color.accent'))
        Text($r('app.string.pairing_verifying'))
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.pairing_verifying_desc', this.pendingAddress))
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
        Text($r('app.string.pairing_verifying_timeout'))
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24 })
  }

  @Builder
  successContent() {
    Column({ space: 14 }) {
      Column() {
        Text('✓')
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.success_text'))
      }
      .width(76)
      .height(76)
      .borderRadius(38)
      .backgroundColor($r('app.color.success_background'))
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)

      Text($r('app.string.pairing_success_title'))
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))

      Text($r('app.string.pairing_success_desc', this.successName))
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)

      Text(this.successAddress)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))

      Button($r('app.string.pairing_done'))
        .type(ButtonType.Normal)
        .width('80%')
        .height(48)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_accent_text'))
        .backgroundColor($r('app.color.accent'))
        .borderRadius(12)
        .margin({ top: 12 })
        .onClick(() => {
          this.finish();
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24 })
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        if (this.step === PairingStep.Scan || this.step === PairingStep.Manual) {
          Column() {
            this.modeTabs()
          }
          .width('100%')
          .padding({ left: 20, right: 20, top: 16 })
        }

        if (this.step === PairingStep.Scan) {
          this.scanContent()
        } else if (this.step === PairingStep.Manual) {
          this.manualContent()
        } else if (this.step === PairingStep.Connecting) {
          this.connectingContent()
        } else if (this.step === PairingStep.Fingerprint) {
          this.fingerprintContent()
        } else if (this.step === PairingStep.Verifying) {
          this.verifyingContent()
        } else {
          this.successContent()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_background'))
    }
    .title(this.pageTitle())
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
