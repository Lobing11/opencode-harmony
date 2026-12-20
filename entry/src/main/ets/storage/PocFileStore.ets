// DEBUG-ONLY (V1.1 Sprint 1 PoC): referenced only by the unregistered PoC pages; not used by release entry points.
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE_NAME: string = 'poc_file_picker';
const KEY_LAST_URI: string = 'last_picked_uri';
const KEY_LAST_NAME: string = 'last_picked_name';
const KEY_LAST_KIND: string = 'last_picked_kind';

export interface PocPickedRecord {
  uri: string;
  name: string;
  kind: string;
}

/**
 * V1.1-02 PoC only: remembers the last URI returned by a system picker so the
 * next process launch can probe whether that URI is still readable.
 * Non-secret data; preferences is sufficient.
 */
export class PocFileStore {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  async savePicked(record: PocPickedRecord): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    await store.put(KEY_LAST_URI, record.uri);
    await store.put(KEY_LAST_NAME, record.name);
    await store.put(KEY_LAST_KIND, record.kind);
    await store.flush();
  }

  async loadPicked(): Promise<PocPickedRecord> {
    const store: preferences.Preferences = await this.getStore();
    const rawUri: preferences.ValueType = await store.get(KEY_LAST_URI, '');
    const rawName: preferences.ValueType = await store.get(KEY_LAST_NAME, '');
    const rawKind: preferences.ValueType = await store.get(KEY_LAST_KIND, '');
    const uri: string = typeof rawUri === 'string' ? rawUri : '';
    const name: string = typeof rawName === 'string' ? rawName : '';
    const kind: string = typeof rawKind === 'string' ? rawKind : '';
    return { uri: uri, name: name, kind: kind };
  }

  async clearPicked(): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    await store.delete(KEY_LAST_URI);
    await store.delete(KEY_LAST_NAME);
    await store.delete(KEY_LAST_KIND);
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
