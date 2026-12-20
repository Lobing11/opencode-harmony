import { common } from '@kit.AbilityKit';
import { BridgeDevice } from '../models/Device';
import { BridgeTransferClient } from '../network/BridgeTransferClient';
import { TransferAuthContext, TransferAuthProvider, TransferService } from '../services/TransferService';
import { AssetDeviceTokenStore } from '../storage/AssetDeviceTokenStore';
import { BridgeCertStore } from '../storage/BridgeCertStore';
import { DevicePreferences } from '../storage/DevicePreferences';
import { LocalTransferFileStore } from '../storage/LocalTransferFileStore';
import { TransferPreferences } from '../storage/TransferPreferences';
import { DeviceStore } from '../store/DeviceStore';

class DeviceAuthProvider implements TransferAuthProvider {
  private readonly context: common.Context;
  private readonly certStore: BridgeCertStore;

  constructor(context: common.Context) {
    this.context = context;
    this.certStore = new BridgeCertStore(context);
  }

  async resolve(deviceId: string): Promise<TransferAuthContext | undefined> {
    const store: DeviceStore = new DeviceStore(new DevicePreferences(this.context), new AssetDeviceTokenStore());
    let devices: BridgeDevice[] = [];
    try {
      devices = await store.load();
    } catch (error) {
      devices = [];
    }
    let device: BridgeDevice | undefined = undefined;
    let index: number = 0;
    while (index < devices.length) {
      if (devices[index].id === deviceId) {
        device = devices[index];
        break;
      }
      index += 1;
    }
    if (device === undefined) {
      return undefined;
    }
    const token: string = await store.tokenFor(deviceId);
    if (token.length === 0) {
      return undefined;
    }
    const auth: TransferAuthContext = {
      host: device.host,
      port: device.port,
      caPath: this.certStore.certPath(deviceId),
      token: token
    };
    return auth;
  }
}

let sharedRuntime: TransferRuntime | undefined = undefined;

/** App-wide owner of the single TransferService queue shared by all pages. */
export class TransferRuntime {
  readonly service: TransferService;
  private loaded: boolean = false;
  private loading: Promise<void> | undefined = undefined;

  constructor(context: common.Context) {
    this.service = new TransferService(
      new BridgeTransferClient(),
      new LocalTransferFileStore(),
      new TransferPreferences(context),
      new DeviceAuthProvider(context)
    );
  }

  async ensureLoaded(): Promise<void> {
    if (this.loaded) {
      return;
    }
    if (this.loading === undefined) {
      this.loading = this.loadOnce();
    }
    await this.loading;
  }

  private async loadOnce(): Promise<void> {
    await this.service.load();
    this.loaded = true;
  }
}

export function getTransferRuntime(context: common.Context): TransferRuntime {
  if (sharedRuntime === undefined) {
    sharedRuntime = new TransferRuntime(context);
  }
  return sharedRuntime;
}
