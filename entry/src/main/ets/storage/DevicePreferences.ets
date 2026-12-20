import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BridgeDevice, StoredDeviceState } from '../models/Device';
import { DevicePersistence } from '../store/DeviceStore';

const STORE_NAME: string = 'bridge_devices';
const KEY_STATE: string = 'devices_v1';

interface RawDevice {
  id?: string;
  name?: string;
  host?: string;
  port?: number;
  certFingerprint?: string;
  createdAt?: number;
  lastConnectedAt?: number;
}

interface RawDeviceState {
  devices?: RawDevice[];
  currentDeviceId?: string;
}

export class DevicePreferences implements DevicePersistence {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  async read(): Promise<StoredDeviceState> {
    const store: preferences.Preferences = await this.getStore();
    const raw: preferences.ValueType = await store.get(KEY_STATE, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return { devices: [], currentDeviceId: '' };
    }
    try {
      const parsed: RawDeviceState = JSON.parse(raw) as RawDeviceState;
      const devices: BridgeDevice[] = [];
      const source: RawDevice[] = parsed.devices === undefined ? [] : parsed.devices;
      if (Array.isArray(source)) {
        let index: number = 0;
        while (index < source.length) {
          const item: RawDevice = source[index];
          if (item !== null && item !== undefined && typeof item.id === 'string' && typeof item.name === 'string'
            && typeof item.host === 'string' && typeof item.port === 'number'
            && typeof item.certFingerprint === 'string') {
            devices.push({
              id: item.id,
              name: item.name,
              host: item.host,
              port: item.port,
              certFingerprint: item.certFingerprint,
              createdAt: typeof item.createdAt === 'number' ? item.createdAt : 0,
              lastConnectedAt: typeof item.lastConnectedAt === 'number' ? item.lastConnectedAt : 0
            });
          }
          index += 1;
        }
      }
      const current: string = typeof parsed.currentDeviceId === 'string' ? parsed.currentDeviceId : '';
      return { devices: devices, currentDeviceId: current };
    } catch (error) {
      return { devices: [], currentDeviceId: '' };
    }
  }

  async write(state: StoredDeviceState): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    try {
      await store.put(KEY_STATE, JSON.stringify(state));
      await store.flush();
    } catch (error) {
      throw new Error('Failed to save device preferences');
    }
  }

  private async getStore(): Promise<preferences.Preferences> {
    if (this.store !== undefined) {
      return this.store;
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
      this.store = store;
      return store;
    } catch (error) {
      throw new Error('Failed to open device preferences');
    }
  }
}
