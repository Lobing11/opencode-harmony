import { BridgeDevice, StoredDeviceState } from '../models/Device';

export interface DevicePersistence {
  read(): Promise<StoredDeviceState>;
  write(state: StoredDeviceState): Promise<void>;
}

export interface DeviceTokenStore {
  save(deviceId: string, token: string): Promise<void>;
  load(deviceId: string): Promise<string>;
  remove(deviceId: string): Promise<void>;
}

export interface DeviceCertStore {
  saveCert(key: string, certPem: string): Promise<string>;
  certPath(key: string): string;
  removeCert(key: string): Promise<void>;
}

/** Pure device list + current selection orchestration; tokens only via DeviceTokenStore. */
export class DeviceStore {
  private readonly persistence: DevicePersistence;
  private readonly tokens: DeviceTokenStore;
  private devices: BridgeDevice[] = [];
  private selectedDeviceId: string = '';

  constructor(persistence: DevicePersistence, tokens: DeviceTokenStore) {
    this.persistence = persistence;
    this.tokens = tokens;
  }

  async load(): Promise<BridgeDevice[]> {
    try {
      const state: StoredDeviceState = await this.persistence.read();
      this.devices = state.devices.slice();
      this.selectedDeviceId = state.currentDeviceId;
    } catch (error) {
      this.devices = [];
      this.selectedDeviceId = '';
    }
    if (this.selectedDeviceId.length === 0 || !this.contains(this.selectedDeviceId)) {
      this.selectedDeviceId = this.devices.length > 0 ? this.devices[0].id : '';
    }
    return this.devices.slice();
  }

  list(): BridgeDevice[] {
    return this.devices.slice();
  }

  current(): BridgeDevice | undefined {
    const id: string = this.selectedDeviceId;
    return this.devices.find((device: BridgeDevice): boolean => device.id === id);
  }

  currentId(): string {
    return this.selectedDeviceId;
  }

  private contains(id: string): boolean {
    return this.devices.some((device: BridgeDevice): boolean => device.id === id);
  }

  private async persist(): Promise<void> {
    const state: StoredDeviceState = { devices: this.devices.slice(), currentDeviceId: this.selectedDeviceId };
    await this.persistence.write(state);
  }

  /** Saves the token first (Asset Store Kit), then the non-secret device record. */
  async add(device: BridgeDevice, token: string): Promise<void> {
    await this.tokens.save(device.id, token);
    const next: BridgeDevice[] = [];
    let index: number = 0;
    while (index < this.devices.length) {
      if (this.devices[index].id !== device.id) {
        next.push(this.devices[index]);
      }
      index += 1;
    }
    next.push(device);
    this.devices = next;
    this.selectedDeviceId = device.id;
    await this.persist();
  }

  async rename(id: string, newName: string): Promise<boolean> {
    const index: number = this.devices.findIndex((device: BridgeDevice): boolean => device.id === id);
    if (index < 0) {
      return false;
    }
    const old: BridgeDevice = this.devices[index];
    const updated: BridgeDevice = {
      id: old.id,
      name: newName,
      host: old.host,
      port: old.port,
      certFingerprint: old.certFingerprint,
      createdAt: old.createdAt,
      lastConnectedAt: old.lastConnectedAt
    };
    const next: BridgeDevice[] = this.devices.slice();
    next[index] = updated;
    this.devices = next;
    await this.persist();
    return true;
  }

  async select(id: string): Promise<boolean> {
    if (!this.contains(id)) {
      return false;
    }
    this.selectedDeviceId = id;
    await this.persist();
    return true;
  }

  async remove(id: string): Promise<void> {
    this.devices = this.devices.filter((device: BridgeDevice): boolean => device.id !== id);
    if (this.selectedDeviceId === id) {
      this.selectedDeviceId = this.devices.length > 0 ? this.devices[0].id : '';
    }
    await this.tokens.remove(id);
    await this.persist();
  }

  async tokenFor(id: string): Promise<string> {
    return await this.tokens.load(id);
  }

  async touch(id: string, timeMs: number): Promise<void> {
    const index: number = this.devices.findIndex((device: BridgeDevice): boolean => device.id === id);
    if (index < 0) {
      return;
    }
    const old: BridgeDevice = this.devices[index];
    const updated: BridgeDevice = {
      id: old.id,
      name: old.name,
      host: old.host,
      port: old.port,
      certFingerprint: old.certFingerprint,
      createdAt: old.createdAt,
      lastConnectedAt: timeMs
    };
    const next: BridgeDevice[] = this.devices.slice();
    next[index] = updated;
    this.devices = next;
    try {
      await this.persist();
    } catch (error) {
      // lastConnectedAt is best-effort metadata
    }
  }
}
