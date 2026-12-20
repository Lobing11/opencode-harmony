import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { BridgeDevice } from '../models/Device';
import {
  CATEGORY_CHECKSUM,
  CATEGORY_FORBIDDEN,
  CATEGORY_LOCAL_READ,
  CATEGORY_NETWORK,
  CATEGORY_NOT_FOUND,
  CATEGORY_PROTOCOL,
  CATEGORY_RESTART,
  CATEGORY_SERVER,
  CATEGORY_SKIPPED,
  CATEGORY_STORAGE,
  CATEGORY_TIMEOUT,
  CATEGORY_UNAUTHORIZED,
  ConflictDecision,
  DIRECTION_DOWNLOAD,
  DIRECTION_UPLOAD,
  isActiveStatus,
  keepBothName,
  POLICY_CANCEL_BATCH,
  POLICY_KEEP_BOTH,
  POLICY_OVERWRITE,
  POLICY_SKIP,
  progressPercentOf,
  STATUS_CANCELED,
  STATUS_COMPLETED,
  STATUS_FAILED,
  STATUS_PREPARING,
  STATUS_QUEUED,
  STATUS_TRANSFERRING,
  STATUS_VERIFYING,
  TransferTask
} from '../models/Transfer';
import {
  copyUriToSandbox,
  ensureDir,
  fileNameFromUri,
  safeFileName,
  writePathToUri
} from '../services/FileImportService';
import { computeEtaSeconds, SpeedTracker } from '../services/TransferMetrics';
import { ConflictRequest, NewTransferInput, TransferService } from '../services/TransferService';
import { AssetDeviceTokenStore } from '../storage/AssetDeviceTokenStore';
import { DevicePreferences } from '../storage/DevicePreferences';
import { DeviceStore } from '../store/DeviceStore';
import { getTransferRuntime, TransferRuntime } from '../store/TransferRuntime';
import { formatSessionTime } from '../utils/DateTime';
import { formatBytes } from '../utils/FileSize';

interface PairingNavParams {
  initialMode: string;
}

interface RemotePickNavParams {
  deviceId: string;
}

const TAB_ACTIVE: string = 'active';
const TAB_HISTORY: string = 'history';

/**
 * V1.1-12 transfer center: serial queue, progress/speed/ETA, cancel, retry,
 * conflict dialog (four choices + apply-to-rest), history and persistence.
 */
@ComponentV2
export struct TransferCenterPage {
  @Local tasks: TransferTask[] = [];
  @Local activeTab: string = TAB_ACTIVE;
  @Local devices: BridgeDevice[] = [];
  @Local currentDeviceId: string = '';
  @Local currentDeviceName: string = '';
  @Local showDevicePicker: boolean = false;
  @Local showConflict: boolean = false;
  @Local conflictFileName: string = '';
  @Local conflictExistingSize: string = '';
  @Local conflictExistingDate: string = '';
  @Local conflictNewSize: string = '';
  @Local conflictTargetPath: string = '';
  @Local conflictBatchMore: boolean = false;
  @Local conflictApplyAll: boolean = false;
  @Local conflictKeepBothName: string = '';
  @Local isImporting: boolean = false;
  @Local showUploadSource: boolean = false;
  @Local saveFailedIds: string[] = [];
  @Local uiTick: number = 0;
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private runtime: TransferRuntime | undefined = undefined;
  private deviceStore: DeviceStore | undefined = undefined;
  private pendingConflict: ((decision: ConflictDecision) => void) | undefined = undefined;
  private trackers: Map<string, SpeedTracker> = new Map<string, SpeedTracker>();
  private tickerId: number = -1;
  private isReady: boolean = false;
  private isShown: boolean = false;
  private listener: () => void = (): void => {
    this.onTasksChanged();
  };

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.deviceStore = new DeviceStore(new DevicePreferences(context), new AssetDeviceTokenStore());
      this.runtime = getTransferRuntime(context);
      this.runtime.service.addListener(this.listener);
      this.runtime.service.setConflictResolver((request: ConflictRequest): Promise<ConflictDecision> =>
        this.handleConflictRequest(request));
      this.runtime.ensureLoaded().then((): void => {
        this.onTasksChanged();
      });
      this.tickerId = setInterval((): void => {
        if (this.hasTransferring()) {
          this.uiTick += 1;
        }
      }, 500);
    }
  }

  aboutToDisappear(): void {
    if (this.tickerId >= 0) {
      clearInterval(this.tickerId);
      this.tickerId = -1;
    }
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.service.removeListener(this.listener);
      const pending: ((decision: ConflictDecision) => void) | undefined = this.pendingConflict;
      this.pendingConflict = undefined;
      this.showConflict = false;
      if (pending !== undefined) {
        const decision: ConflictDecision = { policy: POLICY_CANCEL_BATCH, applyToRest: false };
        pending(decision);
      }
      runtime.service.setConflictResolver(async (request: ConflictRequest): Promise<ConflictDecision> => {
        const decision: ConflictDecision = { policy: POLICY_KEEP_BOTH, applyToRest: false };
        return decision;
      });
    }
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    this.isReady = true;
    if (this.isShown) {
      this.refreshPage();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.refreshPage();
    }
  }

  private refreshPage(): void {
    this.loadDevices();
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.ensureLoaded().then((): void => {
        this.onTasksChanged();
      });
    }
  }

  private async loadDevices(): Promise<void> {
    const store: DeviceStore | undefined = this.deviceStore;
    if (store === undefined) {
      return;
    }
    try {
      this.devices = await store.load();
      this.currentDeviceId = store.currentId();
      const current: BridgeDevice | undefined = store.current();
      this.currentDeviceName = current !== undefined ? current.name : '';
    } catch (error) {
      this.devices = [];
      this.currentDeviceId = '';
      this.currentDeviceName = '';
    }
  }

  private onTasksChanged(): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime === undefined) {
      return;
    }
    const snapshot: TransferTask[] = runtime.service.list();
    const nowMs: number = Date.now();
    const activeIds: string[] = [];
    let index: number = 0;
    while (index < snapshot.length) {
      const task: TransferTask = snapshot[index];
      if (task.status === STATUS_TRANSFERRING) {
        activeIds.push(task.id);
        let tracker: SpeedTracker | undefined = this.trackers.get(task.id);
        if (tracker === undefined) {
          tracker = new SpeedTracker(3000);
          this.trackers.set(task.id, tracker);
          tracker.reset(task.transferredBytes, nowMs);
        } else {
          tracker.add(task.transferredBytes, nowMs);
        }
      }
      index += 1;
    }
    const existingKeys: string[] = [];
    this.trackers.forEach((value: SpeedTracker, key: string): void => {
      existingKeys.push(key);
    });
    let k: number = 0;
    while (k < existingKeys.length) {
      if (activeIds.indexOf(existingKeys[k]) < 0) {
        this.trackers.delete(existingKeys[k]);
      }
      k += 1;
    }
    this.tasks = snapshot;
  }

  private hasTransferring(): boolean {
    let index: number = 0;
    while (index < this.tasks.length) {
      if (this.tasks[index].status === STATUS_TRANSFERRING) {
        return true;
      }
      index += 1;
    }
    return false;
  }

  private activeTasks(): TransferTask[] {
    const result: TransferTask[] = [];
    let index: number = 0;
    while (index < this.tasks.length) {
      const task: TransferTask = this.tasks[index];
      if (isActiveStatus(task.status) || task.status === STATUS_FAILED) {
        result.push(task);
      }
      index += 1;
    }
    result.sort((a: TransferTask, b: TransferTask): number => a.createdAt - b.createdAt);
    return result;
  }

  private historyTasks(): TransferTask[] {
    const result: TransferTask[] = [];
    let index: number = 0;
    while (index < this.tasks.length) {
      const task: TransferTask = this.tasks[index];
      if (task.status === STATUS_COMPLETED || task.status === STATUS_CANCELED) {
        result.push(task);
      }
      index += 1;
    }
    result.sort((a: TransferTask, b: TransferTask): number => b.completedAt - a.completedAt);
    return result;
  }

  private activeCount(): number {
    return this.activeTasks().length;
  }

  private historyCount(): number {
    return this.historyTasks().length;
  }

  private handleConflictRequest(request: ConflictRequest): Promise<ConflictDecision> {
    return new Promise<ConflictDecision>((resolve: (decision: ConflictDecision) => void) => {
      this.conflictFileName = request.fileName;
      this.conflictExistingSize = formatBytes(request.existingSize);
      this.conflictExistingDate = request.existingDate.length > 0 ? request.existingDate : '—';
      this.conflictNewSize = formatBytes(request.newSize);
      this.conflictTargetPath = request.targetPath;
      this.conflictBatchMore = request.batchRemaining > 0;
      this.conflictApplyAll = false;
      this.conflictKeepBothName = keepBothName(request.fileName, 1);
      this.pendingConflict = resolve;
      this.showConflict = true;
    });
  }

  private chooseConflict(policy: string): void {
    const pending: ((decision: ConflictDecision) => void) | undefined = this.pendingConflict;
    this.pendingConflict = undefined;
    this.showConflict = false;
    if (pending === undefined) {
      return;
    }
    let apply: boolean = false;
    if (policy !== POLICY_CANCEL_BATCH) {
      apply = this.conflictBatchMore && this.conflictApplyAll;
    }
    const decision: ConflictDecision = { policy: policy, applyToRest: apply };
    pending(decision);
  }

  private handleBackPressed(): boolean {
    if (this.showConflict) {
      this.chooseConflict(POLICY_CANCEL_BATCH);
      return true;
    }
    if (this.showUploadSource) {
      this.showUploadSource = false;
      return true;
    }
    if (this.showDevicePicker) {
      this.showDevicePicker = false;
      return true;
    }
    return false;
  }

  private openPairing(): void {
    const params: PairingNavParams = { initialMode: 'scan' };
    this.pathStack.pushPathByName('PairingPage', params);
  }

  private onUploadTap(): void {
    if (this.isImporting) {
      return;
    }
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime === undefined) {
      return;
    }
    if (this.currentDeviceId.length === 0) {
      this.toast($r('app.string.transfer_no_device'));
      return;
    }
    this.showUploadSource = true;
  }

  private onDownloadTap(): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime === undefined) {
      return;
    }
    if (this.currentDeviceId.length === 0) {
      this.toast($r('app.string.transfer_no_device'));
      return;
    }
    this.activeTab = TAB_ACTIVE;
    const params: RemotePickNavParams = { deviceId: this.currentDeviceId };
    this.pathStack.pushPathByName('RemotePickPage', params);
  }

  private async pickFromFiles(): Promise<void> {
    this.showUploadSource = false;
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      return;
    }
    let uris: string[] = [];
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 20;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await documentPicker.select(options);
    } catch (error) {
      return;
    }
    await this.importUris(uris);
  }

  private async pickFromPhotos(): Promise<void> {
    this.showUploadSource = false;
    let uris: string[] = [];
    try {
      const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
      options.maxSelectNumber = 20;
      const result: photoAccessHelper.PhotoSelectResult = await photoPicker.select(options);
      uris = result.photoUris;
    } catch (error) {
      return;
    }
    await this.importUris(uris);
  }

  private async importUris(uris: string[]): Promise<void> {
    const context: common.Context | undefined = this.context;
    const runtime: TransferRuntime | undefined = this.runtime;
    if (context === undefined || runtime === undefined || uris.length === 0) {
      return;
    }
    this.isImporting = true;
    await runtime.ensureLoaded();
    const batchId: string = 'batch_' + Date.now().toString();
    const dir: string = context.filesDir + '/upload_sources/' + batchId;
    ensureDir(dir);
    const deviceId: string = this.currentDeviceId;
    const deviceName: string = this.currentDeviceName;
    let failedCount: number = 0;
    let index: number = 0;
    while (index < uris.length) {
      const uri: string = uris[index];
      const fileName: string = safeFileName(fileNameFromUri(uri));
      const destPath: string = dir + '/' + index.toString() + '_' + fileName;
      try {
        await copyUriToSandbox(uri, destPath, 'upload');
        const input: NewTransferInput = {
          direction: DIRECTION_UPLOAD,
          deviceId: deviceId,
          deviceName: deviceName,
          root: 'downloads',
          dir: 'Downloads',
          remotePath: '',
          fileName: fileName,
          localPath: destPath,
          batchId: batchId
        };
        await runtime.service.enqueue(input);
      } catch (error) {
        failedCount += 1;
      }
      index += 1;
    }
    this.isImporting = false;
    this.activeTab = TAB_ACTIVE;
    if (failedCount > 0) {
      this.toast($r('app.string.transfer_upload_prepare_failed'));
    }
  }

  private async saveToFiles(task: TransferTask): Promise<void> {
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      return;
    }
    try {
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [task.fileName];
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      await writePathToUri(task.localPath, uris[0], 'save');
      this.toast($r('app.string.transfer_saved_toast'));
      this.removeSaveFailure(task.id);
    } catch (error) {
      this.toast($r('app.string.transfer_save_failed_toast'));
      this.addSaveFailure(task.id);
    }
  }

  private addSaveFailure(id: string): void {
    if (this.saveFailedIds.indexOf(id) >= 0) {
      return;
    }
    const next: string[] = this.saveFailedIds.slice();
    next.push(id);
    this.saveFailedIds = next;
  }

  private removeSaveFailure(id: string): void {
    if (this.saveFailedIds.indexOf(id) < 0) {
      return;
    }
    const next: string[] = [];
    let index: number = 0;
    while (index < this.saveFailedIds.length) {
      if (this.saveFailedIds[index] !== id) {
        next.push(this.saveFailedIds[index]);
      }
      index += 1;
    }
    this.saveFailedIds = next;
  }

  private async shareExport(task: TransferTask): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) {
      return;
    }
    try {
      const uri: string = fileUri.getUriFromPath(task.localPath);
      const record: systemShare.SharedRecord = { utd: 'general.file', uri: uri, title: task.fileName };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      const options: systemShare.ShareControllerOptions = {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT
      };
      await controller.show(host as common.UIAbilityContext, options);
    } catch (error) {
      this.toast($r('app.string.transfer_share_export_failed'));
    }
  }

  private async selectDevice(device: BridgeDevice): Promise<void> {
    const store: DeviceStore | undefined = this.deviceStore;
    if (store !== undefined) {
      try {
        await store.select(device.id);
      } catch (error) {
        // selection persistence failure keeps previous selection
      }
    }
    this.currentDeviceId = device.id;
    this.currentDeviceName = device.name;
    this.showDevicePicker = false;
  }

  private cancelTask(task: TransferTask): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.service.cancelTask(task.id);
    }
  }

  private retryTask(task: TransferTask): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.service.retryTask(task.id);
    }
  }

  private removeTask(task: TransferTask): void {
    const runtime: TransferRuntime | undefined = this.runtime;
    if (runtime !== undefined) {
      runtime.service.removeTask(task.id);
    }
  }

  private toast(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private percentOf(task: TransferTask): number {
    if (task.status === STATUS_COMPLETED) {
      return 100;
    }
    if (task.status === STATUS_VERIFYING) {
      return 100;
    }
    return progressPercentOf(task.transferredBytes, task.sizeBytes);
  }

  private percentText(task: TransferTask): string {
    return this.percentOf(task).toString() + '%';
  }

  private progressColor(task: TransferTask): Resource {
    if (task.status === STATUS_COMPLETED || task.status === STATUS_VERIFYING) {
      return $r('app.color.success_text');
    }
    if (task.status === STATUS_FAILED) {
      return $r('app.color.error_text');
    }
    if (task.status === STATUS_CANCELED || task.status === STATUS_QUEUED || task.status === STATUS_PREPARING) {
      return $r('app.color.text_tertiary');
    }
    return $r('app.color.accent');
  }

  private statusColor(task: TransferTask): Resource {
    if (task.status === STATUS_COMPLETED) {
      return $r('app.color.success_text');
    }
    if (task.status === STATUS_FAILED) {
      return $r('app.color.error_text');
    }
    if (task.status === STATUS_CANCELED || task.status === STATUS_QUEUED || task.status === STATUS_PREPARING) {
      return $r('app.color.text_secondary');
    }
    if (task.status === STATUS_VERIFYING) {
      return $r('app.color.warning_text');
    }
    return $r('app.color.accent');
  }

  private statusLabel(task: TransferTask): Resource {
    switch (task.status) {
      case STATUS_QUEUED:
        return $r('app.string.transfer_status_queued');
      case STATUS_PREPARING:
        return $r('app.string.transfer_status_preparing');
      case STATUS_TRANSFERRING:
        return task.direction === DIRECTION_UPLOAD
          ? $r('app.string.transfer_status_uploading') : $r('app.string.transfer_status_downloading');
      case STATUS_VERIFYING:
        return $r('app.string.transfer_status_verifying');
      case STATUS_COMPLETED:
        return task.direction === DIRECTION_UPLOAD
          ? $r('app.string.transfer_status_upload_completed') : $r('app.string.transfer_status_download_completed');
      case STATUS_FAILED:
        return task.direction === DIRECTION_UPLOAD
          ? $r('app.string.transfer_status_upload_failed') : $r('app.string.transfer_status_download_failed');
      default:
        return $r('app.string.transfer_status_canceled');
    }
  }

  private errorText(task: TransferTask): Resource {
    switch (task.errorCategory) {
      case CATEGORY_NETWORK:
        return $r('app.string.transfer_error_network');
      case CATEGORY_TIMEOUT:
        return $r('app.string.transfer_error_timeout');
      case CATEGORY_UNAUTHORIZED:
        return $r('app.string.transfer_error_unauthorized');
      case CATEGORY_FORBIDDEN:
        return $r('app.string.transfer_error_forbidden');
      case CATEGORY_NOT_FOUND:
        return $r('app.string.transfer_error_not_found');
      case CATEGORY_STORAGE:
        return $r('app.string.transfer_error_storage');
      case CATEGORY_CHECKSUM:
        return $r('app.string.transfer_error_checksum');
      case CATEGORY_LOCAL_READ:
        return $r('app.string.transfer_error_local_read');
      case CATEGORY_SERVER:
        return $r('app.string.transfer_error_server');
      case CATEGORY_RESTART:
        return $r('app.string.transfer_error_restart');
      case CATEGORY_SKIPPED:
        return $r('app.string.transfer_error_skipped');
      default:
        return $r('app.string.transfer_error_protocol');
    }
  }

  private remoteLine(task: TransferTask): string {
    if (task.direction === DIRECTION_UPLOAD) {
      const target: string = task.remotePath.length > 0 ? task.remotePath : task.dir + '/' + task.fileName;
      return '→ ' + target;
    }
    return '← ' + (task.remotePath.length > 0 ? task.remotePath : task.fileName);
  }

  private speedValue(task: TransferTask): number {
    const tracker: SpeedTracker | undefined = this.trackers.get(task.id);
    if (tracker === undefined) {
      return 0;
    }
    return tracker.speedBytesPerSec(Date.now());
  }

  private speedText(task: TransferTask): Resource {
    const tick: number = this.uiTick;
    const speed: number = this.speedValue(task);
    if (speed <= 0) {
      return $r('app.string.transfer_eta_unknown');
    }
    return $r('app.string.transfer_speed_unit', formatBytes(speed));
  }

  private etaText(task: TransferTask): Resource {
    const tick: number = this.uiTick;
    const speed: number = this.speedValue(task);
    const remaining: number = task.sizeBytes - task.transferredBytes;
    const eta: number = computeEtaSeconds(remaining, speed);
    if (eta < 0) {
      return $r('app.string.transfer_eta_unknown');
    }
    if (eta <= 1) {
      return $r('app.string.transfer_eta_almost');
    }
    if (eta >= 3600) {
      const hours: number = Math.floor(eta / 3600);
      const minutes: number = Math.floor((eta % 3600) / 60);
      return $r('app.string.transfer_eta_hours', hours, minutes);
    }
    return $r('app.string.transfer_eta_seconds', eta);
  }

  private progressLine(task: TransferTask): Resource {
    return $r('app.string.transfer_progress_line', formatBytes(task.transferredBytes), formatBytes(task.sizeBytes));
  }

  private isVerifyingOrTransferring(task: TransferTask): boolean {
    return task.status === STATUS_TRANSFERRING || task.status === STATUS_VERIFYING;
  }

  @Builder
  menuBuilder() {
    Row({ space: 8 }) {
      Button($r('app.string.transfer_download'))
        .type(ButtonType.Normal)
        .height(32)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.accent'))
        .backgroundColor($r('app.color.selected_background'))
        .borderRadius(8)
        .padding({ left: 10, right: 10 })
        .onClick(() => {
          this.onDownloadTap();
        })
      if (!this.isImporting) {
        Button($r('app.string.transfer_upload'))
          .type(ButtonType.Normal)
          .height(32)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.selected_background'))
          .borderRadius(8)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.onUploadTap();
          })
      } else {
        Text($r('app.string.transfer_upload_picker_busy'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
    }
  }

  @Builder
  activeCard(task: TransferTask) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(task.direction === DIRECTION_UPLOAD ? '↑' : '↓')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.accent'))
        Text(task.fileName)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.statusLabel(task))
          .fontSize(12)
          .fontColor(this.statusColor(task))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.remoteLine(task))
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      Progress({ value: task.status === STATUS_PREPARING || task.status === STATUS_QUEUED ? 0 : this.percentOf(task),
        total: 100, type: ProgressType.Linear })
        .width('100%')
        .style({ strokeWidth: 4 })
        .color(this.progressColor(task))

      if (task.status === STATUS_TRANSFERRING) {
        Row({ space: 8 }) {
          Text(this.percentText(task))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(this.progressLine(task))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
          Text(this.speedText(task))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          Blank()
          Text(this.etaText(task))
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
      } else if (task.status === STATUS_VERIFYING) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(14)
            .height(14)
            .color($r('app.color.warning_text'))
          Text($r('app.string.transfer_verifying_hint'))
            .fontSize(12)
            .fontColor($r('app.color.warning_text'))
          Blank()
          Text(this.percentText(task))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      } else if (task.status === STATUS_FAILED) {
        Text(this.errorText(task))
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.error_text'))
          .width('100%')
        Row({ space: 10 }) {
          Button($r('app.string.transfer_retry'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(10)
            .padding({ left: 16, right: 16 })
            .onClick(() => {
              this.retryTask(task);
            })
          Button($r('app.string.transfer_remove'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(10)
            .padding({ left: 16, right: 16 })
            .onClick(() => {
              this.removeTask(task);
            })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
      } else if (task.status === STATUS_QUEUED || task.status === STATUS_PREPARING) {
        Row() {
          Blank()
          Button($r('app.string.transfer_cancel'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(10)
            .padding({ left: 16, right: 16 })
            .onClick(() => {
              this.cancelTask(task);
            })
        }
        .width('100%')
      } else {
        Row() {
          Blank()
          Button($r('app.string.transfer_cancel'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(10)
            .padding({ left: 16, right: 16 })
            .enabled(task.status !== STATUS_VERIFYING)
            .opacity(task.status === STATUS_VERIFYING ? 0.4 : 1)
            .onClick(() => {
              this.cancelTask(task);
            })
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.input_background'))
    .border({ width: 1, color: $r('app.color.border_default') })
  }

  @Builder
  historyCard(task: TransferTask) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(task.status === STATUS_COMPLETED ? '✓' : '–')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(task.status === STATUS_COMPLETED
            ? $r('app.color.success_text') : $r('app.color.text_tertiary'))
        Text(task.fileName)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.statusLabel(task))
          .fontSize(12)
          .fontColor(this.statusColor(task))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.remoteLine(task))
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (task.status === STATUS_COMPLETED) {
        Text($r('app.string.transfer_completed_line', formatBytes(task.sizeBytes),
          formatSessionTime(task.completedAt)))
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Row({ space: 10 }) {
          if (task.direction === DIRECTION_DOWNLOAD) {
            Button($r('app.string.transfer_save_to_files'))
              .type(ButtonType.Normal)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.selected_background'))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.saveToFiles(task);
              })
          }
          Blank()
          Button($r('app.string.transfer_remove_record'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(10)
            .padding({ left: 14, right: 14 })
            .onClick(() => {
              this.removeTask(task);
            })
        }
        .width('100%')
        if (task.direction === DIRECTION_DOWNLOAD && this.saveFailedIds.indexOf(task.id) >= 0) {
          Row({ space: 10 }) {
            Blank()
            Button($r('app.string.transfer_share_export'))
              .type(ButtonType.Normal)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.surface_muted'))
              .borderRadius(10)
              .padding({ left: 14, right: 14 })
              .onClick(() => {
                this.shareExport(task);
              })
          }
          .width('100%')
        }
      } else {
        Text(task.errorCategory === CATEGORY_SKIPPED
          ? $r('app.string.transfer_error_skipped') : $r('app.string.transfer_status_canceled'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        if (task.transferredBytes > 0 && task.errorCategory !== CATEGORY_SKIPPED) {
          Text($r('app.string.transfer_transferred_partial', formatBytes(task.transferredBytes)))
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        Row({ space: 10 }) {
          Blank()
          if (task.errorCategory !== CATEGORY_SKIPPED) {
            Button($r('app.string.transfer_retry'))
              .type(ButtonType.Normal)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.on_accent_text'))
              .backgroundColor($r('app.color.accent'))
              .borderRadius(10)
              .padding({ left: 16, right: 16 })
              .onClick(() => {
                this.retryTask(task);
              })
          }
          Button($r('app.string.transfer_remove_record'))
            .type(ButtonType.Normal)
            .height(38)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(10)
            .padding({ left: 14, right: 14 })
            .onClick(() => {
              this.removeTask(task);
            })
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.input_background'))
    .border({ width: 1, color: $r('app.color.border_default') })
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Center }) {
        Column({ space: 0 }) {
          if (this.devices.length === 0) {
            Column({ space: 16 }) {
              Text($r('app.string.transfer_no_device'))
                .fontSize(20)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text($r('app.string.transfer_no_device_desc'))
                .fontSize(14)
                .lineHeight(22)
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
              Button($r('app.string.transfer_go_add_device'))
                .type(ButtonType.Normal)
                .width('80%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .onClick(() => {
                  this.openPairing();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .padding({ left: 24, right: 24 })
          } else {
            Row({ space: 6 }) {
              Text($r('app.string.transfer_target_device', this.currentDeviceName))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Blank()
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 16, bottom: 10 })
            .onClick(() => {
              this.showDevicePicker = true;
            })

            Row() {
              Row() {
                Text($r('app.string.transfer_tab_active_count', this.activeCount().toString()))
                  .fontSize(14)
                  .fontWeight(this.activeTab === TAB_ACTIVE ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.activeTab === TAB_ACTIVE ? $r('app.color.accent') : $r('app.color.text_secondary'))
              }
              .layoutWeight(1)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(10)
              .backgroundColor(this.activeTab === TAB_ACTIVE
                ? $r('app.color.selected_background') : Color.Transparent)
              .onClick(() => {
                this.activeTab = TAB_ACTIVE;
              })
              Row() {
                Text($r('app.string.transfer_tab_history_count', this.historyCount().toString()))
                  .fontSize(14)
                  .fontWeight(this.activeTab === TAB_HISTORY ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.activeTab === TAB_HISTORY ? $r('app.color.accent') : $r('app.color.text_secondary'))
              }
              .layoutWeight(1)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(10)
              .backgroundColor(this.activeTab === TAB_HISTORY
                ? $r('app.color.selected_background') : Color.Transparent)
              .onClick(() => {
                this.activeTab = TAB_HISTORY;
              })
            }
            .width('100%')
            .padding(4)
            .margin({ left: 20, right: 20 })
            .borderRadius(14)
            .backgroundColor($r('app.color.input_background'))
            .border({ width: 1, color: $r('app.color.border_default') })
            .width('92%')

            if (this.isImporting) {
              Row({ space: 10 }) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color($r('app.color.accent'))
                Text($r('app.string.transfer_upload_picker_busy'))
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 12 })
            }

            if (this.activeTab === TAB_ACTIVE) {
              if (this.activeTasks().length === 0) {
                Column({ space: 8 }) {
                  Text($r('app.string.transfer_empty_active_title'))
                    .fontSize(17)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text($r('app.string.transfer_empty_active_desc'))
                    .fontSize(13)
                    .lineHeight(20)
                    .fontColor($r('app.color.text_secondary'))
                    .textAlign(TextAlign.Center)
                }
                .width('100%')
                .layoutWeight(1)
                .justifyContent(FlexAlign.Center)
                .padding({ left: 24, right: 24 })
              } else {
                List({ space: 12 }) {
                  ForEach(this.activeTasks(), (task: TransferTask): void => {
                    ListItem() {
                      this.activeCard(task)
                    }
                  }, (task: TransferTask): string => task.id + '|' + task.status + '|' + task.transferredBytes.toString()
                    + '|' + task.errorCategory + '|' + task.fileName + '|' + task.sizeBytes.toString() + '|'
                    + (task.status === STATUS_TRANSFERRING ? this.uiTick : 0))
                }
                .width('100%')
                .layoutWeight(1)
                .padding({ left: 20, right: 20, top: 12, bottom: 20 })
                .scrollBar(BarState.Off)
              }
            } else {
              if (this.historyTasks().length === 0) {
                Column({ space: 8 }) {
                  Text($r('app.string.transfer_empty_history_title'))
                    .fontSize(17)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text($r('app.string.transfer_empty_history_desc'))
                    .fontSize(13)
                    .lineHeight(20)
                    .fontColor($r('app.color.text_secondary'))
                    .textAlign(TextAlign.Center)
                }
                .width('100%')
                .layoutWeight(1)
                .justifyContent(FlexAlign.Center)
                .padding({ left: 24, right: 24 })
              } else {
                List({ space: 12 }) {
                  ForEach(this.historyTasks(), (task: TransferTask): void => {
                    ListItem() {
                      this.historyCard(task)
                    }
                  }, (task: TransferTask): string => task.id + '|' + task.status + '|' + task.errorCategory + '|'
                    + task.transferredBytes.toString() + '|' + task.fileName)
                }
                .width('100%')
                .layoutWeight(1)
                .padding({ left: 20, right: 20, top: 12, bottom: 20 })
                .scrollBar(BarState.Off)
              }
            }
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.page_background'))

        if (this.showDevicePicker) {
          Stack({ alignContent: Alignment.Bottom }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
              .onClick(() => {
                this.showDevicePicker = false;
              })
            Column({ space: 8 }) {
              Text($r('app.string.transfer_select_device_title'))
                .fontSize(13)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .padding({ left: 4, bottom: 4 })
              ForEach(this.devices, (device: BridgeDevice): void => {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(device.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(device.host + ':' + device.port.toString())
                      .fontSize(12)
                      .fontColor($r('app.color.text_secondary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  if (device.id === this.currentDeviceId) {
                    Text($r('app.string.selected_tag'))
                      .fontSize(12)
                      .fontColor($r('app.color.accent'))
                  }
                }
                .width('100%')
                .padding(12)
                .borderRadius(10)
                .backgroundColor(device.id === this.currentDeviceId
                  ? $r('app.color.selected_background') : $r('app.color.surface_muted'))
                .onClick(() => {
                  this.selectDevice(device);
                })
              }, (device: BridgeDevice): string => device.id)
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
                  this.showDevicePicker = false;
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

        if (this.showUploadSource) {
          Stack({ alignContent: Alignment.Bottom }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
              .onClick(() => {
                this.showUploadSource = false;
              })
            Column({ space: 8 }) {
              Text($r('app.string.transfer_upload_source_title'))
                .fontSize(13)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .padding({ left: 4, bottom: 4 })
              Button($r('app.string.transfer_source_files'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .onClick(() => {
                  this.pickFromFiles();
                })
              Button($r('app.string.transfer_source_photos'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .onClick(() => {
                  this.pickFromPhotos();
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
                  this.showUploadSource = false;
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

        if (this.showConflict) {
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#66000000')
            Column({ space: 10 }) {
              Text($r('app.string.transfer_conflict_title'))
                .fontSize(17)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Text(this.conflictFileName)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text($r('app.string.transfer_conflict_existing', this.conflictExistingSize, this.conflictExistingDate))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              Text($r('app.string.transfer_conflict_new', this.conflictNewSize))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              Text($r('app.string.transfer_conflict_target', this.conflictTargetPath))
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Button($r('app.string.transfer_conflict_keep_both', this.conflictKeepBothName))
                .type(ButtonType.Normal)
                .width('100%')
                .height(46)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .margin({ top: 6 })
                .onClick(() => {
                  this.chooseConflict(POLICY_KEEP_BOTH);
                })
              Button($r('app.string.transfer_conflict_overwrite'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(46)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.error_text'))
                .backgroundColor($r('app.color.error_background'))
                .borderRadius(12)
                .onClick(() => {
                  this.chooseConflict(POLICY_OVERWRITE);
                })
              Button($r('app.string.transfer_conflict_skip'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(46)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(12)
                .onClick(() => {
                  this.chooseConflict(POLICY_SKIP);
                })

              if (this.conflictBatchMore) {
                Row({ space: 8 }) {
                  Toggle({ type: ToggleType.Checkbox, isOn: this.conflictApplyAll })
                    .width(22)
                    .height(22)
                    .selectedColor($r('app.color.accent'))
                    .onChange((isOn: boolean) => {
                      this.conflictApplyAll = isOn;
                    })
                  Text($r('app.string.transfer_conflict_apply_all'))
                    .fontSize(13)
                    .fontColor($r('app.color.text_secondary'))
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ top: 2, bottom: 2 })
              }

              Button($r('app.string.transfer_conflict_cancel_batch'))
                .type(ButtonType.Normal)
                .width('100%')
                .height(44)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_secondary'))
                .backgroundColor($r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .borderRadius(12)
                .onClick(() => {
                  this.chooseConflict(POLICY_CANCEL_BATCH);
                })
            }
            .width('90%')
            .padding(20)
            .borderRadius(20)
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
    .title($r('app.string.transfer_center_title'))
    .menus(this.menuBuilder)
    .onBackPressed(() => this.handleBackPressed())
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
