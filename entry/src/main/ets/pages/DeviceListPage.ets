import { common } from '@kit.AbilityKit';
import { BridgeDevice } from '../models/Device';
import { DIRECTION_UPLOAD } from '../models/Transfer';
import { BridgeClient } from '../network/BridgeClient';
import { AssetDeviceTokenStore } from '../storage/AssetDeviceTokenStore';
import { BridgeCertStore } from '../storage/BridgeCertStore';
import { DevicePreferences } from '../storage/DevicePreferences';
import { NewTransferInput } from '../services/TransferService';
import { DeviceStore } from '../store/DeviceStore';
import { getTransferRuntime, TransferRuntime } from '../store/TransferRuntime';
import { formatSessionTime } from '../utils/DateTime';

export interface DeviceListParams {
  mode?: string;
  sharedFiles?: string[];
}

export interface DeviceSelectResult {
  deviceId: string;
}

interface PairingNavParams {
  initialMode: string;
}

interface DeviceRow {
  device: BridgeDevice;
  status: string;
}

const STATUS_CHECKING: string = 'checking';
const STATUS_ONLINE: string = 'online';
const STATUS_OFFLINE: string = 'offline';

/**
 * V1.1-11 device list (manage / select modes).
 * - Reads paired devices from DeviceStore (preferences + Asset Store Kit tokens)
 * - Pings GET /api/v1/info per device with its pinned certificate (caPath)
 * - Supports select-as-current, rename, unbind with confirmation
 */
@ComponentV2
export struct DeviceListPage {
  @Local rows: DeviceRow[] = [];
  @Local isLoading: boolean = true;
  @Local loadFailed: boolean = false;
  @Local currentId: string = '';
  @Local pageMode: string = 'manage';
  @Local sharedFileCount: number = 0;
  @Local showRename: boolean = false;
  @Local renameTargetId: string = '';
  @Local renameInput: string = '';
  @Local showUnbind: boolean = false;
  @Local unbindTargetId: string = '';
  @Local unbindTargetName: string = '';
  @Local showMore: boolean = false;
  @Local moreTargetId: string = '';
  @Local activeTransfers: number = 0;
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private store: DeviceStore | undefined = undefined;
  private certStore: BridgeCertStore | undefined = undefined;
  private client: BridgeClient = new BridgeClient();
  private runtime: TransferRuntime | undefined = undefined;
  private transferListener: () => void = (): void => {
    this.refreshTransferCount();
  };
  private sharedFiles: string[] = [];
  private isReady: boolean = false;
  private isShown: boolean = false;
  private pingToken: number = 0;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.store = new DeviceStore(new DevicePreferences(context), new AssetDeviceTokenStore());
      this.certStore = new BridgeCertStore(context);
      this.runtime = getTransferRuntime(context);
      this.runtime.service.addListener(this.transferListener);
      this.runtime.ensureLoaded().then((): void => {
        this.refreshTransferCount();
      });
    }
  }

  aboutToDisappear(): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.service.removeListener(this.transferListener);
    }
  }

  private refreshTransferCount(): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      this.activeTransfers = runtime.service.activeCount();
    }
  }

  private openTransfer(): void {
    const params: Record<string, Object> = {};
    this.pathStack.pushPathByName('TransferCenterPage', params);
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: DeviceListParams | undefined = ctx.pathInfo.param as DeviceListParams | undefined;
    if (params !== undefined && params !== null) {
      if (typeof params.mode === 'string' && params.mode.length > 0) {
        this.pageMode = params.mode;
      }
      if (params.sharedFiles !== undefined && params.sharedFiles !== null) {
        this.sharedFiles = params.sharedFiles.slice();
        this.sharedFileCount = this.sharedFiles.length;
      }
    }
    this.isReady = true;
    if (this.isShown) {
      this.loadDevices();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.loadDevices();
    }
  }

  private async loadDevices(): Promise<void> {
    const store: DeviceStore | undefined = this.store;
    if (store === undefined) {
      this.isLoading = false;
      this.loadFailed = true;
      return;
    }
    this.isLoading = true;
    this.loadFailed = false;
    try {
      const loaded: BridgeDevice[] = await store.load();
      const nextRows: DeviceRow[] = [];
      let index: number = 0;
      while (index < loaded.length) {
        nextRows.push({ device: loaded[index], status: STATUS_CHECKING });
        index += 1;
      }
      this.rows = nextRows;
      this.currentId = store.currentId();
    } catch (error) {
      this.rows = [];
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
    }
    this.pingAll();
  }

  private pingAll(): void {
    this.pingToken += 1;
    const token: number = this.pingToken;
    const snapshot: DeviceRow[] = this.rows.slice();
    let index: number = 0;
    while (index < snapshot.length) {
      this.pingOne(token, snapshot[index].device);
      index += 1;
    }
  }

  private async pingOne(token: number, device: BridgeDevice): Promise<void> {
    const certStore: BridgeCertStore | undefined = this.certStore;
    let online: boolean = false;
    if (certStore !== undefined) {
      online = await this.client.ping(device.host, device.port, certStore.certPath(device.id));
    }
    if (token !== this.pingToken) {
      return;
    }
    if (online) {
      const nowMs: number = Date.now();
      const store: DeviceStore | undefined = this.store;
      if (store !== undefined) {
        try {
          await store.touch(device.id, nowMs);
        } catch (error) {
          // best-effort metadata
        }
      }
      this.updateRow(device.id, STATUS_ONLINE, nowMs);
    } else {
      this.updateRow(device.id, STATUS_OFFLINE, 0);
    }
  }

  private updateRow(id: string, status: string, connectedAtMs: number): void {
    const next: DeviceRow[] = [];
    let index: number = 0;
    while (index < this.rows.length) {
      const row: DeviceRow = this.rows[index];
      if (row.device.id === id) {
        const old: BridgeDevice = row.device;
        const device: BridgeDevice = {
          id: old.id,
          name: old.name,
          host: old.host,
          port: old.port,
          certFingerprint: old.certFingerprint,
          createdAt: old.createdAt,
          lastConnectedAt: connectedAtMs > 0 ? connectedAtMs : old.lastConnectedAt
        };
        next.push({ device: device, status: status.length > 0 ? status : row.status });
      } else {
        next.push(row);
      }
      index += 1;
    }
    this.rows = next;
  }

  private updateName(id: string, name: string): void {
    const next: DeviceRow[] = [];
    let index: number = 0;
    while (index < this.rows.length) {
      const row: DeviceRow = this.rows[index];
      if (row.device.id === id) {
        const old: BridgeDevice = row.device;
        const device: BridgeDevice = {
          id: old.id,
          name: name,
          host: old.host,
          port: old.port,
          certFingerprint: old.certFingerprint,
          createdAt: old.createdAt,
          lastConnectedAt: old.lastConnectedAt
        };
        next.push({ device: device, status: row.status });
      } else {
        next.push(row);
      }
      index += 1;
    }
    this.rows = next;
  }

  private findRow(id: string): DeviceRow | undefined {
    let index: number = 0;
    while (index < this.rows.length) {
      if (this.rows[index].device.id === id) {
        return this.rows[index];
      }
      index += 1;
    }
    return undefined;
  }

  private async onCardTap(row: DeviceRow): Promise<void> {
    const store: DeviceStore | undefined = this.store;
    if (store === undefined) {
      return;
    }
    try {
      await store.select(row.device.id);
      this.currentId = row.device.id;
    } catch (error) {
      this.toast($r('app.string.status_unknown_error_generic'));
      return;
    }
    if (this.pageMode === 'select') {
      const runtime: TransferRuntime | undefined = this.runtime;
      if (runtime === undefined || this.sharedFiles.length === 0) {
        return;
      }
      await runtime.ensureLoaded();
      const batchId: string = 'share_' + Date.now().toString();
      let index: number = 0;
      while (index < this.sharedFiles.length) {
        const localPath: string = this.sharedFiles[index];
        const slash: number = localPath.lastIndexOf('/');
        const fileName: string = slash >= 0 ? localPath.substring(slash + 1) : localPath;
        const input: NewTransferInput = {
          direction: DIRECTION_UPLOAD,
          deviceId: row.device.id,
          deviceName: row.device.name,
          root: 'downloads',
          dir: 'Downloads',
          remotePath: '',
          fileName: fileName,
          localPath: localPath,
          batchId: batchId
        };
        await runtime.service.enqueue(input);
        index += 1;
      }
      const params: Record<string, Object> = {};
      this.pathStack.replacePathByName('TransferCenterPage', params);
    }
  }

  private openMore(row: DeviceRow): void {
    this.moreTargetId = row.device.id;
    this.showMore = true;
  }

  private openRename(): void {
    const row: DeviceRow | undefined = this.findRow(this.moreTargetId);
    if (row === undefined) {
      return;
    }
    this.renameTargetId = row.device.id;
    this.renameInput = row.device.name;
    this.showMore = false;
    this.showRename = true;
  }

  private openUnbind(): void {
    const row: DeviceRow | undefined = this.findRow(this.moreTargetId);
    if (row === undefined) {
      return;
    }
    this.unbindTargetId = row.device.id;
    this.unbindTargetName = row.device.name;
    this.showMore = false;
    this.showUnbind = true;
  }

  private closeRename(): void {
    this.showRename = false;
    this.renameTargetId = '';
    this.renameInput = '';
  }

  private closeUnbind(): void {
    this.showUnbind = false;
    this.unbindTargetId = '';
    this.unbindTargetName = '';
  }

  private renameIssue(): string {
    const trimmed: string = this.renameInput.trim();
    if (trimmed.length === 0) {
      return 'empty';
    }
    if (trimmed.length > 32) {
      return 'too_long';
    }
    return '';
  }

  private async confirmRename(): Promise<void> {
    if (this.renameIssue().length > 0) {
      return;
    }
    const store: DeviceStore | undefined = this.store;
    const targetId: string = this.renameTargetId;
    const newName: string = this.renameInput.trim();
    if (store === undefined || targetId.length === 0) {
      return;
    }
    try {
      const renamed: boolean = await store.rename(targetId, newName);
      if (!renamed) {
        this.closeRename();
        return;
      }
      this.updateName(targetId, newName);
      this.closeRename();
      this.toast($r('app.string.device_renamed_toast'));
    } catch (error) {
      this.toast($r('app.string.status_unknown_error_generic'));
    }
  }

  private async confirmUnbind(): Promise<void> {
    const store: DeviceStore | undefined = this.store;
    const targetId: string = this.unbindTargetId;
    if (store === undefined || targetId.length === 0) {
      return;
    }
    try {
      await store.remove(targetId);
      this.closeUnbind();
      this.toast($r('app.string.device_unbound_toast'));
      await this.loadDevices();
    } catch (error) {
      this.toast($r('app.string.status_unknown_error_generic'));
    }
  }

  private toast(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private openPairing(initialMode: string): void {
    const params: PairingNavParams = { initialMode: initialMode };
    this.pathStack.pushPathByName('PairingPage', params);
  }

  private pageTitle(): Resource {
    return this.pageMode === 'select' ? $r('app.string.device_select_title') : $r('app.string.device_list_title');
  }

  @Builder
  menuBuilder() {
    Button(this.activeTransfers > 0
      ? $r('app.string.device_transfer_with_count', this.activeTransfers.toString())
      : $r('app.string.device_transfer_button'))
      .type(ButtonType.Normal)
      .height(32)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.accent'))
      .backgroundColor($r('app.color.selected_background'))
      .borderRadius(8)
      .padding({ left: 12, right: 12 })
      .onClick(() => {
        this.openTransfer();
      })
  }

  private subtitleText(): Resource {
    return this.pageMode === 'select' ? $r('app.string.device_select_subtitle') : $r('app.string.device_list_subtitle');
  }

  private statusText(status: string): Resource {
    if (status === STATUS_ONLINE) {
      return $r('app.string.device_status_online');
    }
    if (status === STATUS_OFFLINE) {
      return $r('app.string.device_status_offline');
    }
    return $r('app.string.device_status_checking');
  }

  private statusColor(status: string): Resource {
    if (status === STATUS_ONLINE) {
      return $r('app.color.success_text');
    }
    if (status === STATUS_OFFLINE) {
      return $r('app.color.text_tertiary');
    }
    return $r('app.color.warning_text');
  }

  private lastSeenText(timestampMs: number): Resource {
    if (timestampMs <= 0 || timestampMs !== timestampMs) {
      return $r('app.string.device_last_seen_never');
    }
    const nowMs: number = Date.now();
    const diffMs: number = nowMs - timestampMs;
    if (diffMs < 60000) {
      return $r('app.string.device_last_seen_just_now_full');
    }
    if (diffMs < 3600000) {
      return $r('app.string.device_last_seen_minutes', Math.floor(diffMs / 60000));
    }
    if (diffMs < 86400000) {
      return $r('app.string.device_last_seen_hours', Math.floor(diffMs / 3600000));
    }
    if (diffMs < 7 * 86400000) {
      return $r('app.string.device_last_seen_days', Math.floor(diffMs / 86400000));
    }
    return $r('app.string.device_last_seen', formatSessionTime(timestampMs));
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Center }) {
        Column({ space: 0 }) {
          if (this.isLoading) {
            Column({ space: 12 }) {
              LoadingProgress()
                .width(28)
                .height(28)
                .color($r('app.color.accent'))
              Text($r('app.string.device_loading'))
                .fontSize(14)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else if (this.loadFailed) {
            Column({ space: 16 }) {
              Text($r('app.string.device_load_failed'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.error_text'))
              Button($r('app.string.action_retry'))
                .type(ButtonType.Normal)
                .height(46)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .padding({ left: 28, right: 28 })
                .onClick(() => {
                  this.loadDevices();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .padding({ left: 24, right: 24 })
          } else if (this.rows.length === 0) {
            Column({ space: 16 }) {
              Column({ space: 8 }) {
                Text($r('app.string.device_list_empty_title'))
                  .fontSize(20)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                Text($r('app.string.device_list_empty_desc'))
                  .fontSize(14)
                  .lineHeight(22)
                  .fontColor($r('app.color.text_secondary'))
                  .textAlign(TextAlign.Center)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)

              Button($r('app.string.device_add_button'))
                .type(ButtonType.Normal)
                .width('80%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .onClick(() => {
                  this.openPairing('scan');
                })

              Button($r('app.string.device_manual_add_button'))
                .type(ButtonType.Normal)
                .width('80%')
                .height(46)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .borderRadius(12)
                .onClick(() => {
                  this.openPairing('manual');
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .padding({ left: 24, right: 24 })
          } else {
            Column({ space: 4 }) {
              Row() {
                Text(this.subtitleText())
                  .fontSize(12)
                  .fontColor($r('app.color.text_tertiary'))
                Blank()
                if (this.sharedFileCount > 0) {
                  Text($r('app.string.device_shared_files_count', this.sharedFileCount.toString()))
                    .fontSize(12)
                    .fontColor($r('app.color.accent'))
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 16, bottom: 8 })

            List({ space: 12 }) {
              ForEach(this.rows, (row: DeviceRow): void => {
                ListItem() {
                  Column({ space: 8 }) {
                    Row({ space: 8 }) {
                      Row()
                        .width(9)
                        .height(9)
                        .borderRadius(5)
                        .backgroundColor(this.statusColor(row.status))
                      Text(row.device.name)
                        .fontSize(17)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(this.statusText(row.status))
                        .fontSize(12)
                        .fontColor(this.statusColor(row.status))
                      if (this.pageMode !== 'select') {
                        Button($r('app.string.device_more_button'))
                          .type(ButtonType.Normal)
                          .height(30)
                          .fontSize(12)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.accent'))
                          .backgroundColor($r('app.color.selected_background'))
                          .borderRadius(8)
                          .padding({ left: 10, right: 10 })
                          .onClick(() => {
                            this.openMore(row);
                          })
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Text($r('app.string.device_type_address', row.device.host + ':' + row.device.port.toString()))
                      .fontSize(12)
                      .lineHeight(18)
                      .fontColor($r('app.color.text_secondary'))
                      .width('100%')

                    Text(this.lastSeenText(row.device.lastConnectedAt))
                      .fontSize(12)
                      .fontColor($r('app.color.text_tertiary'))
                      .width('100%')

                    if (this.currentId === row.device.id && row.status === STATUS_OFFLINE) {
                      Text($r('app.string.device_offline_hint'))
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor($r('app.color.warning_text'))
                        .width('100%')
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                  .padding(16)
                  .borderRadius(16)
                  .backgroundColor(this.currentId === row.device.id
                    ? $r('app.color.selected_background')
                    : $r('app.color.input_background'))
                  .border({
                    width: 1,
                    color: this.currentId === row.device.id
                      ? $r('app.color.accent')
                      : $r('app.color.border_default')
                  })
                  .onClick(() => {
                    this.onCardTap(row);
                  })
                }
              }, (row: DeviceRow): string => row.device.id + '|' + row.status + '|' + row.device.name + '|'
                + row.device.lastConnectedAt.toString() + '|' + (this.currentId === row.device.id ? '1' : '0'))
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 20, right: 20, bottom: 12 })
            .scrollBar(BarState.Off)

            if (this.pageMode !== 'select') {
              Row() {
                Button($r('app.string.device_add_button'))
                  .type(ButtonType.Normal)
                  .width('100%')
                  .height(48)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.on_accent_text'))
                  .backgroundColor($r('app.color.accent'))
                  .borderRadius(12)
                  .onClick(() => {
                    this.openPairing('scan');
                  })
              }
              .width('100%')
              .padding({ left: 20, right: 20, bottom: 20 })
            }
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.page_background'))

        if (this.showRename) {
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
              .onClick(() => {
                this.closeRename();
              })
            Column({ space: 12 }) {
              Text($r('app.string.device_rename_title'))
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              TextInput({ text: this.renameInput, placeholder: $r('app.string.device_rename_placeholder') })
                .width('100%')
                .height(44)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(10)
                .maxLength(32)
                .onChange((value: string) => {
                  this.renameInput = value;
                })
              if (this.renameIssue() === 'empty') {
                Text($r('app.string.device_rename_empty'))
                  .fontSize(12)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
              }
              Row({ space: 12 }) {
                Button($r('app.string.device_cancel_button'))
                  .type(ButtonType.Normal)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(15)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(12)
                  .onClick(() => {
                    this.closeRename();
                  })
                Button($r('app.string.device_save_button'))
                  .type(ButtonType.Normal)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.on_accent_text'))
                  .backgroundColor($r('app.color.accent'))
                  .borderRadius(12)
                  .enabled(this.renameIssue().length === 0)
                  .opacity(this.renameIssue().length === 0 ? 1 : 0.4)
                  .onClick(() => {
                    this.confirmRename();
                  })
              }
              .width('100%')
            }
            .width('88%')
            .padding(20)
            .borderRadius(20)
            .backgroundColor($r('app.color.input_background'))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showUnbind) {
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
              .onClick(() => {
                this.closeUnbind();
              })
            Column({ space: 12 }) {
              Text($r('app.string.device_unbind_title'))
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Text($r('app.string.device_unbind_message', this.unbindTargetName))
                .fontSize(14)
                .lineHeight(21)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              Row({ space: 12 }) {
                Button($r('app.string.device_cancel_button'))
                  .type(ButtonType.Normal)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(15)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(12)
                  .onClick(() => {
                    this.closeUnbind();
                  })
                Button($r('app.string.device_unbind_confirm'))
                  .type(ButtonType.Normal)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.input_background'))
                  .backgroundColor($r('app.color.error_text'))
                  .borderRadius(12)
                  .onClick(() => {
                    this.confirmUnbind();
                  })
              }
              .width('100%')
            }
            .width('88%')
            .padding(20)
            .borderRadius(20)
            .backgroundColor($r('app.color.input_background'))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showMore) {
          Stack({ alignContent: Alignment.Bottom }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
              .onClick(() => {
                this.showMore = false;
              })
            Column({ space: 8 }) {
              Text($r('app.string.device_more_title'))
                .fontSize(13)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .padding({ left: 4, bottom: 4 })
              Button($r('app.string.device_rename_action'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .onClick(() => {
                  this.openRename();
                })
              Button($r('app.string.device_unbind_action'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.error_text'))
                .backgroundColor($r('app.color.error_background'))
                .borderRadius(12)
                .onClick(() => {
                  this.openUnbind();
                })
              Button($r('app.string.device_cancel_button'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontColor($r('app.color.text_secondary'))
                .backgroundColor($r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .borderRadius(12)
                .onClick(() => {
                  this.showMore = false;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 24 })
            .borderRadius({ topLeft: 20, topRight: 20 })
            .backgroundColor($r('app.color.input_background'))
          }
          .width('100%')
          .height('100%')
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_background'))
    }
    .title(this.pageTitle())
    .menus(this.menuBuilder)
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
