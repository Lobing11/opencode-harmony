import { describe, it, expect } from '@ohos/hypium';
import {
  ConfigCredentials,
  ConfigPreferences,
  ServerConfigStore,
  ServerConfigValues,
  StoredServerConfig
} from '../main/ets/storage/ServerConfigStore';

class MemoryPreferences implements ConfigPreferences {
  address: string = '';
  port: number = 4096;
  writeCount: number = 0;
  failWrite: boolean = false;

  async read(): Promise<ServerConfigValues> {
    return { address: this.address, port: this.port };
  }

  async write(values: ServerConfigValues): Promise<void> {
    if (this.failWrite) {
      throw new Error('preferences write failed');
    }
    this.address = values.address;
    this.port = values.port;
    this.writeCount += 1;
  }
}

class MemoryCredentials implements ConfigCredentials {
  password: string = '';
  saveCount: number = 0;
  failSave: boolean = false;

  async save(password: string): Promise<void> {
    if (this.failSave) {
      throw new Error('credential save failed');
    }
    this.password = password;
    this.saveCount += 1;
  }

  async load(): Promise<string> {
    return this.password;
  }
}

async function expectRejects(promise: Promise<void>): Promise<boolean> {
  try {
    await promise;
    return false;
  } catch (error) {
    return true;
  }
}

export default function storageTest() {
  describe('serverConfigStore', () => {
    it('returns defaults when nothing has been saved', 0, async () => {
      const store: ServerConfigStore = new ServerConfigStore(new MemoryPreferences(), new MemoryCredentials());
      const loaded: StoredServerConfig = await store.load();
      expect(loaded.address).assertEqual('');
      expect(loaded.port).assertEqual(4096);
      expect(loaded.password).assertEqual('');
    });

    it('round-trips address, port and password', 0, async () => {
      const store: ServerConfigStore = new ServerConfigStore(new MemoryPreferences(), new MemoryCredentials());
      await store.save('192.168.1.50', 5000, 'secret-密码');
      const loaded: StoredServerConfig = await store.load();
      expect(loaded.address).assertEqual('192.168.1.50');
      expect(loaded.port).assertEqual(5000);
      expect(loaded.password).assertEqual('secret-密码');
    });

    it('keeps the password out of the preferences backend', 0, async () => {
      const preferences: MemoryPreferences = new MemoryPreferences();
      const credentials: MemoryCredentials = new MemoryCredentials();
      const store: ServerConfigStore = new ServerConfigStore(preferences, credentials);
      await store.save('192.168.1.50', 4096, 'top-secret');
      expect(credentials.saveCount).assertEqual(1);
      expect(preferences.writeCount).assertEqual(1);
      expect(JSON.stringify(await preferences.read()).indexOf('top-secret') === -1).assertTrue();
    });

    it('restores the configuration through a new store instance (app restart)', 0, async () => {
      const preferences: MemoryPreferences = new MemoryPreferences();
      const credentials: MemoryCredentials = new MemoryCredentials();
      const first: ServerConfigStore = new ServerConfigStore(preferences, credentials);
      await first.save('10.0.0.8', 4097, 'first');
      const second: ServerConfigStore = new ServerConfigStore(preferences, credentials);
      const loaded: StoredServerConfig = await second.load();
      expect(loaded.address).assertEqual('10.0.0.8');
      expect(loaded.port).assertEqual(4097);
      expect(loaded.password).assertEqual('first');
    });

    it('overwrites a previously saved configuration', 0, async () => {
      const preferences: MemoryPreferences = new MemoryPreferences();
      const credentials: MemoryCredentials = new MemoryCredentials();
      const store: ServerConfigStore = new ServerConfigStore(preferences, credentials);
      await store.save('192.168.1.50', 4096, 'first');
      await store.save('192.168.1.51', 5000, 'second');
      const loaded: StoredServerConfig = await store.load();
      expect(loaded.address).assertEqual('192.168.1.51');
      expect(loaded.port).assertEqual(5000);
      expect(loaded.password).assertEqual('second');
      expect(preferences.address).assertEqual('192.168.1.51');
      expect(preferences.port).assertEqual(5000);
    });

    it('does not write preferences when saving the credential fails', 0, async () => {
      const preferences: MemoryPreferences = new MemoryPreferences();
      const credentials: MemoryCredentials = new MemoryCredentials();
      credentials.failSave = true;
      const store: ServerConfigStore = new ServerConfigStore(preferences, credentials);
      expect(await expectRejects(store.save('192.168.1.50', 4096, 'secret'))).assertTrue();
      expect(preferences.writeCount).assertEqual(0);
    });

    it('surfaces a preferences failure from save', 0, async () => {
      const preferences: MemoryPreferences = new MemoryPreferences();
      preferences.failWrite = true;
      const store: ServerConfigStore = new ServerConfigStore(preferences, new MemoryCredentials());
      expect(await expectRejects(store.save('192.168.1.50', 4096, 'secret'))).assertTrue();
    });
  });
}
