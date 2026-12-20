import { common } from '@kit.AbilityKit';
import { BridgeDevice } from '../models/Device';
import { DIRECTION_DOWNLOAD } from '../models/Transfer';
import { BridgeFsClient } from '../network/BridgeFsClient';
import { RemoteEntry, RemoteRoot } from '../network/BridgeTypes';
import { safeFileName } from '../services/FileImportService';
import { classifyTransferError } from '../services/TransferErrors';
import { NewTransferInput } from '../services/TransferService';
import { AssetDeviceTokenStore } from '../storage/AssetDeviceTokenStore';
import { BridgeCertStore } from '../storage/BridgeCertStore';
import { DevicePreferences } from '../storage/DevicePreferences';
import { DeviceStore } from '../store/DeviceStore';
import { getTransferRuntime, TransferRuntime } from '../store/TransferRuntime';
import { formatBytes } from '../utils/FileSize';

export interface RemotePickParams {
  deviceId: string;
}

interface BreadcrumbItem {
  label: string;
  path: string;
}

const ERROR_OFFLINE: string = 'offline';
const ERROR_UNAUTHORIZED: string = 'unauthorized';
const ERROR_FORBIDDEN: string = 'forbidden';
const ERROR_NOT_FOUND: string = 'notFound';
const ERROR_TIMEOUT: string = 'timeout';
const ERROR_SERVER: string = 'server';
const ERROR_PROTOCOL: string = 'protocol';
const ERROR_DEVICE_MISSING: string = 'deviceMissing';

function safeSegment(value: string): string {
  let output: string = '';
  let index: number = 0;
  while (index < value.length) {
    const ch: string = value.charAt(index);
    const code: number = value.charCodeAt(index);
    const allowed: boolean = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
      || ch === '_' || ch === '-';
    output += allowed ? ch : '_';
    index += 1;
  }
  return output.length > 0 ? output : 'device';
}

/**
 * V1.1-13 read-only remote file picker used to enqueue downloads.
 * Lists allowed roots and directories over GET /api/v1/fs/* with pagination.
 */
@ComponentV2
export struct RemotePickPage {
  @Local roots: RemoteRoot[] = [];
  @Local currentRootId: string = '';
  @Local currentRootName: string = '';
  @Local currentPath: string = '';
  @Local entries: RemoteEntry[] = [];
  @Local selectedKeys: string[] = [];
  @Local isLoading: boolean = true;
  @Local loadingMore: boolean = false;
  @Local hasError: boolean = false;
  @Local errorKind: string = ERROR_OFFLINE;
  @Local cursor: string = '';
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private client: BridgeFsClient = new BridgeFsClient();
  private deviceId: string = '';
  private deviceName: string = '';
  private host: string = '';
  private port: number = 4098;
  private caPath: string = '';
  private token: string = '';
  private isReady: boolean = false;
  private isShown: boolean = false;
  private loadedOnce: boolean = false;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext();
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: RemotePickParams | undefined = ctx.pathInfo.param as RemotePickParams | undefined;
    if (params !== undefined && params !== null && typeof params.deviceId === 'string') {
      this.deviceId = params.deviceId;
    }
    this.isReady = true;
    if (this.isShown) {
      this.startIfNeeded();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.startIfNeeded();
    }
  }

  private startIfNeeded(): void {
    if (this.loadedOnce) {
      return;
    }
    this.loadedOnce = true;
    this.prepare();
  }

  private async prepare(): Promise<void> {
    const context: common.Context | undefined = this.context;
    if (context === undefined || this.deviceId.length === 0) {
      this.setErrorKind(ERROR_DEVICE_MISSING);
      return;
    }
    try {
      const store: DeviceStore = new DeviceStore(new DevicePreferences(context), new AssetDeviceTokenStore());
      const devices: BridgeDevice[] = await store.load();
      let device: BridgeDevice | undefined = undefined;
      let index: number = 0;
      while (index < devices.length) {
        if (devices[index].id === this.deviceId) {
          device = devices[index];
          break;
        }
        index += 1;
      }
      const token: string = await store.tokenFor(this.deviceId);
      if (device === undefined || token.length === 0) {
        this.setErrorKind(ERROR_DEVICE_MISSING);
        return;
      }
      const certStore: BridgeCertStore = new BridgeCertStore(context);
      this.host = device.host;
      this.port = device.port;
      this.deviceName = device.name;
      this.token = token;
      this.caPath = certStore.certPath(this.deviceId);
    } catch (error) {
      this.setErrorKind(ERROR_DEVICE_MISSING);
      return;
    }
    await this.loadRoots();
  }

  private async loadRoots(): Promise<void> {
    this.isLoading = true;
    this.hasError = false;
    this.entries = [];
    this.roots = [];
    this.currentRootId = '';
    this.currentRootName = '';
    this.currentPath = '';
    try {
      const loaded: RemoteRoot[] = await this.client.listRoots(this.host, this.port, this.caPath, this.token);
      this.roots = loaded;
      if (loaded.length === 1) {
        await this.chooseRoot(loaded[0]);
        return;
      }
      this.isLoading = false;
    } catch (error) {
      this.setErrorFrom(error as Object);
    }
  }

  private async chooseRoot(root: RemoteRoot): Promise<void> {
    this.currentRootId = root.id;
    this.currentRootName = root.name;
    await this.loadDir('', false, '');
  }

  private async loadDir(path: string, append: boolean, cursor: string): Promise<void> {
    if (append) {
      this.loadingMore = true;
    } else {
      this.isLoading = true;
      this.hasError = false;
      this.entries = [];
      this.cursor = '';
      this.currentPath = path;
    }
    try {
      const result = await this.client.list(this.host, this.port, this.caPath, this.token, this.currentRootId, path,
        cursor, 200);
      if (append) {
        this.entries = this.entries.concat(result.entries);
        this.loadingMore = false;
      } else {
        this.entries = result.entries;
        this.isLoading = false;
      }
      this.cursor = result.cursor;
    } catch (error) {
      this.loadingMore = false;
      this.setErrorFrom(error as Object);
    }
  }

  private loadMore(): void {
    if (this.isLoading || this.loadingMore || this.hasError || this.cursor.length === 0) {
      return;
    }
    this.loadDir(this.currentPath, true, this.cursor);
  }

  private retry(): void {
    if (this.token.length === 0) {
      this.loadedOnce = true;
      this.prepare();
      return;
    }
    if (this.currentRootId.length === 0) {
      this.loadRoots();
    } else {
      this.loadDir(this.currentPath, false, '');
    }
  }

  private setErrorFrom(error: Object): void {
    this.isLoading = false;
    this.loadingMore = false;
    const cls = classifyTransferError(error);
    this.hasError = true;
    switch (cls.category) {
      case 'unauthorized':
        this.errorKind = ERROR_UNAUTHORIZED;
        break;
      case 'forbidden':
        this.errorKind = ERROR_FORBIDDEN;
        break;
      case 'notFound':
        this.errorKind = ERROR_NOT_FOUND;
        break;
      case 'timeout':
        this.errorKind = ERROR_TIMEOUT;
        break;
      case 'server':
        this.errorKind = ERROR_SERVER;
        break;
      case 'protocol':
        this.errorKind = ERROR_PROTOCOL;
        break;
      default:
        this.errorKind = ERROR_OFFLINE;
        break;
    }
  }

  private setErrorKind(kind: string): void {
    this.isLoading = false;
    this.hasError = true;
    this.errorKind = kind;
  }

  private errorMessage(): Resource {
    switch (this.errorKind) {
      case ERROR_DEVICE_MISSING:
        return $r('app.string.remote_pick_device_missing');
      case ERROR_UNAUTHORIZED:
        return $r('app.string.transfer_error_unauthorized');
      case ERROR_FORBIDDEN:
        return $r('app.string.transfer_error_forbidden');
      case ERROR_NOT_FOUND:
        return $r('app.string.transfer_error_not_found');
      case ERROR_TIMEOUT:
        return $r('app.string.transfer_error_timeout');
      case ERROR_SERVER:
        return $r('app.string.transfer_error_server');
      case ERROR_PROTOCOL:
        return $r('app.string.transfer_error_protocol');
      default:
        return $r('app.string.remote_pick_offline');
    }
  }

  private joinPath(base: string, name: string): string {
    return base.length === 0 ? name : base + '/' + name;
  }

  private breadcrumbs(): BreadcrumbItem[] {
    const items: BreadcrumbItem[] = [];
    const rootItem: BreadcrumbItem = { label: this.currentRootName, path: '' };
    items.push(rootItem);
    if (this.currentPath.length === 0) {
      return items;
    }
    const segments: string[] = this.currentPath.split('/');
    let accumulated: string = '';
    let index: number = 0;
    while (index < segments.length) {
      const segment: string = segments[index];
      if (segment.length > 0) {
        accumulated = accumulated.length === 0 ? segment : accumulated + '/' + segment;
        const item: BreadcrumbItem = { label: segment, path: accumulated };
        items.push(item);
      }
      index += 1;
    }
    return items;
  }

  private keyFor(entry: RemoteEntry): string {
    return this.currentRootId + '|' + this.joinPath(this.currentPath, entry.name);
  }

  private isSelected(entry: RemoteEntry): boolean {
    return this.selectedKeys.indexOf(this.keyFor(entry)) >= 0;
  }

  private onEntryTap(entry: RemoteEntry): void {
    if (entry.type === 'dir') {
      this.loadDir(this.joinPath(this.currentPath, entry.name), false, '');
      return;
    }
    const key: string = this.keyFor(entry);
    if (this.selectedKeys.indexOf(key) >= 0) {
      const next: string[] = [];
      let index: number = 0;
      while (index < this.selectedKeys.length) {
        if (this.selectedKeys[index] !== key) {
          next.push(this.selectedKeys[index]);
        }
        index += 1;
      }
      this.selectedKeys = next;
    } else {
      const next: string[] = this.selectedKeys.slice();
      next.push(key);
      this.selectedKeys = next;
    }
  }

  private async onDownloadTap(): Promise<void> {
    const context: common.Context | undefined = this.context;
    if (context === undefined || this.selectedKeys.length === 0) {
      return;
    }
    const runtime: TransferRuntime = getTransferRuntime(context);
    await runtime.ensureLoaded();
    const batchId: string = 'down_' + Date.now().toString();
    const localDir: string = context.filesDir + '/downloads/' + safeSegment(this.deviceId);
    let index: number = 0;
    while (index < this.selectedKeys.length) {
      const key: string = this.selectedKeys[index];
      const sep: number = key.indexOf('|');
      if (sep > 0) {
        const rootId: string = key.substring(0, sep);
        const relPath: string = key.substring(sep + 1);
        const slash: number = relPath.lastIndexOf('/');
        const fileName: string = slash >= 0 ? relPath.substring(slash + 1) : relPath;
        const localPath: string = localDir + '/' + safeFileName(fileName);
        const input: NewTransferInput = {
          direction: DIRECTION_DOWNLOAD,
          deviceId: this.deviceId,
          deviceName: this.deviceName,
          root: rootId,
          dir: 'Downloads',
          remotePath: relPath,
          fileName: fileName,
          localPath: localPath,
          batchId: batchId
        };
        await runtime.service.enqueue(input);
      }
      index += 1;
    }
    this.pathStack.pop();
  }

  private pageTitle(): Resource {
    return $r('app.string.remote_pick_title');
  }

  @Builder
  menuBuilder() {
    Button($r('app.string.remote_pick_download_count', this.selectedKeys.length.toString()))
      .type(ButtonType.Normal)
      .height(32)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.selectedKeys.length > 0 ? $r('app.color.accent') : $r('app.color.text_tertiary'))
      .backgroundColor(this.selectedKeys.length > 0
        ? $r('app.color.selected_background') : $r('app.color.surface_muted'))
      .borderRadius(8)
      .padding({ left: 12, right: 12 })
      .enabled(this.selectedKeys.length > 0)
      .onClick(() => {
        this.onDownloadTap();
      })
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        if (this.isLoading) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color($r('app.color.accent'))
            Text($r('app.string.remote_pick_loading'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.hasError) {
          Column({ space: 16 }) {
            Text(this.errorMessage())
              .fontSize(15)
              .lineHeight(22)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.error_text'))
              .textAlign(TextAlign.Center)
            Row({ space: 12 }) {
              Button($r('app.string.action_retry'))
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(44)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .onClick(() => {
                  this.retry();
                })
              Button($r('app.string.pairing_back'))
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(44)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .borderRadius(12)
                .onClick(() => {
                  this.pathStack.pop();
                })
            }
            .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
        } else if (this.currentRootId.length === 0) {
          if (this.roots.length === 0) {
            Column() {
              Text($r('app.string.remote_pick_empty'))
                .fontSize(15)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            Column({ space: 8 }) {
              Text($r('app.string.remote_pick_roots_title'))
                .fontSize(12)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .padding({ left: 4, bottom: 4 })
              List({ space: 10 }) {
                ForEach(this.roots, (root: RemoteRoot): void => {
                  ListItem() {
                    Row({ space: 10 }) {
                      Text('📁')
                        .fontSize(18)
                      Text(root.name)
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .layoutWeight(1)
                      Text('›')
                        .fontSize(18)
                        .fontColor($r('app.color.text_tertiary'))
                    }
                    .width('100%')
                    .padding(16)
                    .borderRadius(14)
                    .backgroundColor($r('app.color.input_background'))
                    .border({ width: 1, color: $r('app.color.border_default') })
                    .onClick(() => {
                      this.chooseRoot(root);
                    })
                  }
                }, (root: RemoteRoot): string => root.id)
              }
              .width('100%')
              .layoutWeight(1)
              .scrollBar(BarState.Off)
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 20, right: 20, top: 16 })
            .alignItems(HorizontalAlign.Start)
          }
        } else {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.breadcrumbs(), (item: BreadcrumbItem, index: number): void => {
                Row({ space: 6 }) {
                  Text(item.label)
                    .fontSize(13)
                    .fontWeight(item.path === this.currentPath ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(item.path === this.currentPath ? $r('app.color.text_primary') : $r('app.color.accent'))
                    .onClick(() => {
                      if (item.path !== this.currentPath) {
                        this.loadDir(item.path, false, '');
                      }
                    })
                  if (index < this.breadcrumbs().length - 1) {
                    Text('›')
                      .fontSize(13)
                      .fontColor($r('app.color.text_tertiary'))
                  }
                }
                .alignItems(VerticalAlign.Center)
              })
            }
            .padding({ left: 20, right: 20, top: 12, bottom: 8 })
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)

          if (this.entries.length === 0) {
            Column() {
              Text($r('app.string.remote_pick_empty'))
                .fontSize(15)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 8 }) {
              ForEach(this.entries, (entry: RemoteEntry): void => {
                ListItem() {
                  Row({ space: 10 }) {
                    Text(entry.type === 'dir' ? '📁' : '📄')
                      .fontSize(17)
                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      if (entry.type !== 'dir') {
                        Text(formatBytes(entry.size))
                          .fontSize(12)
                          .fontColor($r('app.color.text_secondary'))
                          .width('100%')
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (entry.type === 'dir') {
                      Text('›')
                        .fontSize(18)
                        .fontColor($r('app.color.text_tertiary'))
                    } else {
                      Row() {
                        if (this.isSelected(entry)) {
                          Text('✓')
                            .fontSize(13)
                            .fontWeight(FontWeight.Bold)
                            .fontColor($r('app.color.on_accent_text'))
                        }
                      }
                      .width(22)
                      .height(22)
                      .justifyContent(FlexAlign.Center)
                      .alignItems(VerticalAlign.Center)
                      .borderRadius(6)
                      .border({
                        width: 1,
                        color: this.isSelected(entry) ? $r('app.color.accent') : $r('app.color.text_tertiary')
                      })
                      .backgroundColor(this.isSelected(entry) ? $r('app.color.accent') : Color.Transparent)
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                  .borderRadius(12)
                  .backgroundColor(this.isSelected(entry)
                    ? $r('app.color.selected_background') : $r('app.color.input_background'))
                  .border({ width: 1, color: $r('app.color.border_default') })
                  .onClick(() => {
                    this.onEntryTap(entry);
                  })
                }
              }, (entry: RemoteEntry): string => entry.type + '|' + entry.name + '|' + entry.size.toString())
              if (this.loadingMore) {
                ListItem() {
                  Row({ space: 8 }) {
                    LoadingProgress()
                      .width(16)
                      .height(16)
                      .color($r('app.color.accent'))
                    Text($r('app.string.remote_pick_loading_more'))
                      .fontSize(12)
                      .fontColor($r('app.color.text_secondary'))
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.Center)
                  .padding(10)
                }
              }
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 20, right: 20 })
            .scrollBar(BarState.Off)
            .onReachEnd(() => {
              this.loadMore();
            })
          }

          Text($r('app.string.remote_pick_root_hint'))
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ left: 20, right: 20, top: 8, bottom: 16 })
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
