import { common } from '@kit.AbilityKit';
import {
  AddressIssue,
  DEFAULT_PORT,
  PasswordIssue,
  PortIssue,
  validateAddress,
  validatePassword,
  validatePortText
} from '../network/ServerAddress';
import { OpenCodeErrorKind } from '../network/OpenCodeError';
import { HealthCheckResult, HealthCheckService } from '../services/HealthCheckService';
import { ServerConfigStore, StoredServerConfig } from '../storage/ServerConfigStore';
import { ServerPreferences } from '../storage/ServerPreferences';
import { CredentialStore } from '../storage/CredentialStore';

enum PageStatus {
  None = 'none',
  Invalid = 'invalid',
  Saving = 'saving',
  SaveFailed = 'saveFailed',
  LoadFailed = 'loadFailed',
  Checking = 'checking',
  Connected = 'connected',
  AuthFailed = 'authFailed',
  Forbidden = 'forbidden',
  ConnectionFailed = 'connectionFailed',
  Timeout = 'timeout',
  ConfigError = 'configError',
  NotFound = 'notFound',
  InvalidRequest = 'invalidRequest',
  Conflict = 'conflict',
  RateLimited = 'rateLimited',
  ServerUnavailable = 'serverUnavailable',
  ServerError = 'serverError',
  ProtocolError = 'protocolError',
  UnknownError = 'unknownError'
}

function statusForErrorKind(kind: OpenCodeErrorKind): PageStatus {
  switch (kind) {
    case OpenCodeErrorKind.Unauthorized:
      return PageStatus.AuthFailed;
    case OpenCodeErrorKind.Forbidden:
      return PageStatus.Forbidden;
    case OpenCodeErrorKind.Connection:
      return PageStatus.ConnectionFailed;
    case OpenCodeErrorKind.Timeout:
      return PageStatus.Timeout;
    case OpenCodeErrorKind.Config:
      return PageStatus.ConfigError;
    case OpenCodeErrorKind.NotFound:
      return PageStatus.NotFound;
    case OpenCodeErrorKind.InvalidRequest:
      return PageStatus.InvalidRequest;
    case OpenCodeErrorKind.Conflict:
      return PageStatus.Conflict;
    case OpenCodeErrorKind.RateLimited:
      return PageStatus.RateLimited;
    case OpenCodeErrorKind.ServerUnavailable:
      return PageStatus.ServerUnavailable;
    case OpenCodeErrorKind.Server:
      return PageStatus.ServerError;
    case OpenCodeErrorKind.Protocol:
      return PageStatus.ProtocolError;
    default:
      return PageStatus.UnknownError;
  }
}

function shortDetail(message: string): string {
  const trimmed: string = message.trim();
  if (trimmed.length === 0) {
    return '';
  }
  return trimmed.length > 200 ? trimmed.substring(0, 200) + '…' : trimmed;
}

@ComponentV2
export struct ServerConfigPage {
  @Local addressText: string = '';
  @Local portText: string = `${DEFAULT_PORT}`;
  @Local passwordText: string = '';
  @Local isAddressTouched: boolean = false;
  @Local isPortTouched: boolean = false;
  @Local isPasswordTouched: boolean = false;
  @Local status: PageStatus = PageStatus.None;
  @Local connectedVersion: string = '';
  @Local errorStatusCode: number = 0;
  @Local errorDetail: string = '';
  private configStore: ServerConfigStore | undefined = undefined;
  private pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context !== undefined) {
      this.configStore = new ServerConfigStore(new ServerPreferences(context), new CredentialStore());
      this.restoreSavedConfig();
    } else {
      this.status = PageStatus.LoadFailed;
    }
  }

  private async restoreSavedConfig(): Promise<void> {
    const store: ServerConfigStore | undefined = this.configStore;
    if (store === undefined) {
      return;
    }
    let saved: StoredServerConfig;
    try {
      saved = await store.load();
    } catch (error) {
      this.status = PageStatus.LoadFailed;
      return;
    }
    if (saved.address.length > 0) {
      this.addressText = saved.address;
    }
    this.portText = `${saved.port}`;
    if (saved.password.length > 0) {
      this.passwordText = saved.password;
    }
    if (saved.address.length > 0 && saved.password.length > 0) {
      await this.runHealthCheck(saved.address, saved.port, saved.password);
    }
  }

  private async connect(): Promise<void> {
    const store: ServerConfigStore | undefined = this.configStore;
    if (store === undefined) {
      return;
    }
    this.isAddressTouched = true;
    this.isPortTouched = true;
    this.isPasswordTouched = true;
    if (!this.isConfigValid()) {
      this.status = PageStatus.Invalid;
      this.errorDetail = '';
      return;
    }
    const address: string = this.addressText.trim();
    const port: number = Number.parseInt(this.portText.trim(), 10);
    const password: string = this.passwordText;
    this.status = PageStatus.Saving;
    this.errorDetail = '';
    try {
      await store.save(address, port, password);
    } catch (error) {
      this.status = PageStatus.SaveFailed;
      return;
    }
    await this.runHealthCheck(address, port, password);
  }

  private async runHealthCheck(address: string, port: number, password: string): Promise<void> {
    this.status = PageStatus.Checking;
    this.errorDetail = '';
    try {
      const service: HealthCheckService = HealthCheckService.forServer(address, port, password);
      const result: HealthCheckResult = await service.check();
      if (result.isConnected) {
        this.connectedVersion = result.version;
        this.errorDetail = '';
        this.status = PageStatus.Connected;
      } else {
        this.errorStatusCode = result.statusCode;
        this.errorDetail = shortDetail(result.serverMessage);
        this.status = statusForErrorKind(result.errorKind);
      }
    } catch (error) {
      this.errorDetail = '';
      this.status = PageStatus.UnknownError;
    }
  }

  private isBusy(): boolean {
    return this.status === PageStatus.Saving || this.status === PageStatus.Checking;
  }

  private addressIssue(): AddressIssue {
    return validateAddress(this.addressText);
  }

  private portIssue(): PortIssue {
    return validatePortText(this.portText);
  }

  private passwordIssue(): PasswordIssue {
    return validatePassword(this.passwordText);
  }

  private shouldShowAddressError(): boolean {
    return this.isAddressTouched && this.addressIssue() !== AddressIssue.None;
  }

  private shouldShowPortError(): boolean {
    return this.isPortTouched && this.portIssue() !== PortIssue.None;
  }

  private shouldShowPasswordError(): boolean {
    return this.isPasswordTouched && this.passwordIssue() !== PasswordIssue.None;
  }

  private isConfigValid(): boolean {
    return this.addressIssue() === AddressIssue.None &&
      this.portIssue() === PortIssue.None &&
      this.passwordIssue() === PasswordIssue.None;
  }

  private clearStatusOnEdit(): void {
    this.status = PageStatus.None;
    this.errorDetail = '';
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

  private statusText(): Resource {
    switch (this.status) {
      case PageStatus.Invalid:
        return $r('app.string.config_invalid_message');
      case PageStatus.Saving:
        return $r('app.string.config_saving_message');
      case PageStatus.SaveFailed:
        return $r('app.string.config_save_failed_message');
      case PageStatus.LoadFailed:
        return $r('app.string.config_load_failed_message');
      case PageStatus.Checking:
        return $r('app.string.status_checking');
      case PageStatus.Connected:
        return $r('app.string.status_connected', this.connectedVersion);
      case PageStatus.AuthFailed:
        return $r('app.string.status_auth_failed');
      case PageStatus.Forbidden:
        return $r('app.string.status_forbidden');
      case PageStatus.ConnectionFailed:
        return $r('app.string.status_connection_failed');
      case PageStatus.Timeout:
        return $r('app.string.status_timeout');
      case PageStatus.ConfigError:
        return $r('app.string.status_config_error');
      case PageStatus.NotFound:
        return $r('app.string.status_not_found');
      case PageStatus.InvalidRequest:
        return $r('app.string.status_invalid_request');
      case PageStatus.Conflict:
        return $r('app.string.status_conflict');
      case PageStatus.RateLimited:
        return $r('app.string.status_rate_limited');
      case PageStatus.ServerUnavailable:
        return $r('app.string.status_server_unavailable', `${this.errorStatusCode}`);
      case PageStatus.ServerError:
        return $r('app.string.status_server_error', `${this.errorStatusCode}`);
      case PageStatus.ProtocolError:
        return $r('app.string.status_protocol_error');
      default:
        return $r('app.string.status_unknown_error');
    }
  }

  private statusColor(): Resource {
    if (this.status === PageStatus.Connected) {
      return $r('app.color.success_text');
    }
    if (this.isBusy()) {
      return $r('app.color.text_secondary');
    }
    return $r('app.color.error_text');
  }

  private statusBackground(): Resource {
    if (this.status === PageStatus.Connected) {
      return $r('app.color.success_background');
    }
    if (this.isBusy()) {
      return $r('app.color.surface_muted');
    }
    return $r('app.color.error_background');
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          Column({ space: 6 }) {
            Text($r('app.string.server_config_title'))
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text($r('app.string.server_config_subtitle'))
              .fontSize(14)
              .lineHeight(22)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 16 }) {
            Column({ space: 8 }) {
              Text($r('app.string.address_label'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              TextInput({ placeholder: $r('app.string.address_placeholder'), text: this.addressText })
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_tertiary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_default') })
                .onChange((value: string) => {
                  this.addressText = value;
                  this.isAddressTouched = true;
                  this.clearStatusOnEdit();
                })
              if (this.shouldShowAddressError()) {
                Text(this.addressErrorText())
                  .fontSize(12)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Text($r('app.string.port_label'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              TextInput({ placeholder: $r('app.string.port_placeholder'), text: this.portText })
                .type(InputType.Number)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_tertiary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_default') })
                .onChange((value: string) => {
                  this.portText = value;
                  this.isPortTouched = true;
                  this.clearStatusOnEdit();
                })
              if (this.shouldShowPortError()) {
                Text(this.portErrorText())
                  .fontSize(12)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Text($r('app.string.password_label'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              TextInput({ placeholder: $r('app.string.password_placeholder'), text: this.passwordText })
                .type(InputType.Password)
                .showPasswordIcon(true)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_tertiary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_default') })
                .onChange((value: string) => {
                  this.passwordText = value;
                  this.isPasswordTouched = true;
                  this.clearStatusOnEdit();
                })
              if (this.shouldShowPasswordError()) {
                Text($r('app.string.error_password_empty'))
                  .fontSize(12)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Button($r('app.string.connect_button'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(12)
            .enabled(!this.isBusy())
            .onClick(() => {
              this.connect();
            })

          if (this.status !== PageStatus.None) {
            Column({ space: 6 }) {
              if (this.isBusy()) {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(14)
                    .height(14)
                    .color($r('app.color.text_secondary'))
                  Text(this.statusText())
                    .fontSize(13)
                    .lineHeight(20)
                    .fontColor(this.statusColor())
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              } else {
                Text(this.statusText())
                  .fontSize(13)
                  .lineHeight(20)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.statusColor())
                  .width('100%')
              }
              if (this.errorDetail.length > 0) {
                Text($r('app.string.error_server_detail', this.errorDetail))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_secondary'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .borderRadius(12)
            .backgroundColor(this.statusBackground())
          }

          if (this.status === PageStatus.Connected) {
            Button($r('app.string.config_projects_button'))
              .type(ButtonType.Normal)
              .width('100%')
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.selected_background'))
              .borderRadius(12)
              .onClick(() => {
                this.pathStack.pop();
              })
          }

          Row({ space: 10 }) {
            Text($r('app.string.about_entry_title'))
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
            Text('›')
              .fontSize(18)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .height(52)
          .padding({ left: 16, right: 16 })
          .borderRadius(14)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            const params: Record<string, Object> = {};
            this.pathStack.pushPathByName('AboutPage', params);
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 20, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .backgroundColor($r('app.color.page_background'))
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .title($r('app.string.server_settings_title'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
  }
}
