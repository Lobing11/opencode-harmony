import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { UpdateCache, UpdateCacheStore } from '../services/UpdateService';

const STORE_NAME: string = 'update_cache';
const KEY_CACHE: string = 'update_check_cache_v1';

interface RawUpdateCache {
  checkedAt?: number;
  tagName?: string;
  name?: string;
  htmlUrl?: string;
  publishedAt?: string;
  body?: string;
  compareResult?: string;
}

export class UpdatePreferences implements UpdateCacheStore {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  private async getStore(): Promise<preferences.Preferences> {
    if (this.store !== undefined) {
      return this.store;
    }
    const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
    this.store = store;
    return store;
  }

  async read(): Promise<UpdateCache | undefined> {
    const store: preferences.Preferences = await this.getStore();
    const raw: preferences.ValueType = await store.get(KEY_CACHE, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return undefined;
    }
    try {
      const parsed: RawUpdateCache = JSON.parse(raw) as RawUpdateCache;
      if (parsed === null || parsed === undefined || typeof parsed.checkedAt !== 'number'
        || typeof parsed.tagName !== 'string' || typeof parsed.htmlUrl !== 'string'
        || typeof parsed.compareResult !== 'string') {
        return undefined;
      }
      const cache: UpdateCache = {
        checkedAt: parsed.checkedAt,
        tagName: parsed.tagName,
        name: typeof parsed.name === 'string' ? parsed.name : '',
        htmlUrl: parsed.htmlUrl,
        publishedAt: typeof parsed.publishedAt === 'string' ? parsed.publishedAt : '',
        body: typeof parsed.body === 'string' ? parsed.body : '',
        compareResult: parsed.compareResult
      };
      return cache;
    } catch (error) {
      return undefined;
    }
  }

  async write(cache: UpdateCache): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    await store.put(KEY_CACHE, JSON.stringify(cache));
    await store.flush();
  }
}
