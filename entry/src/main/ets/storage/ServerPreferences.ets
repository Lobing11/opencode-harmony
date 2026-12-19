import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DEFAULT_PORT, isValidPort } from '../network/ServerAddress';
import { ConfigPreferences, ServerConfigValues } from './ServerConfigStore';

const STORE_NAME: string = 'server_config';
const KEY_ADDRESS: string = 'server_address';
const KEY_PORT: string = 'server_port';

/**
 * Stores the non-secret part of the server configuration in preferences.
 * Passwords never pass through this class; they live in CredentialStore.
 */
export class ServerPreferences implements ConfigPreferences {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  async read(): Promise<ServerConfigValues> {
    const store: preferences.Preferences = await this.getStore();
    const rawAddress: preferences.ValueType = await store.get(KEY_ADDRESS, '');
    const rawPort: preferences.ValueType = await store.get(KEY_PORT, DEFAULT_PORT);
    const address: string = typeof rawAddress === 'string' ? rawAddress : '';
    let port: number = DEFAULT_PORT;
    if (typeof rawPort === 'number' && isValidPort(rawPort)) {
      port = rawPort;
    }
    return { address: address, port: port };
  }

  async write(values: ServerConfigValues): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    await store.put(KEY_ADDRESS, values.address);
    await store.put(KEY_PORT, values.port);
    await store.flush();
  }

  private async getStore(): Promise<preferences.Preferences> {
    if (this.store !== undefined) {
      return this.store;
    }
    const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
    this.store = store;
    return store;
  }
}
