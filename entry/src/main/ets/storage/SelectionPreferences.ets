import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { SelectionPersistence, StoredSelection } from '../store/AppStateStore';

const STORE_NAME: string = 'app_selection';
const KEY_PROJECT_ID: string = 'selected_project_id';
const KEY_SESSION_ID: string = 'selected_session_id';

/**
 * Stores the non-secret selection state (current project / session IDs).
 * Passwords stay in CredentialStore.
 */
export class SelectionPreferences implements SelectionPersistence {
  private readonly context: common.Context;
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.Context) {
    this.context = context;
  }

  async read(): Promise<StoredSelection> {
    const store: preferences.Preferences = await this.getStore();
    try {
      const rawProject: preferences.ValueType = await store.get(KEY_PROJECT_ID, '');
      const rawSession: preferences.ValueType = await store.get(KEY_SESSION_ID, '');
      return {
        projectID: typeof rawProject === 'string' ? rawProject : '',
        sessionID: typeof rawSession === 'string' ? rawSession : ''
      };
    } catch (error) {
      throw new Error('Failed to read selection preferences');
    }
  }

  async write(selection: StoredSelection): Promise<void> {
    const store: preferences.Preferences = await this.getStore();
    try {
      await store.put(KEY_PROJECT_ID, selection.projectID);
      await store.put(KEY_SESSION_ID, selection.sessionID);
      await store.flush();
    } catch (error) {
      throw new Error('Failed to save selection preferences');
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
      throw new Error('Failed to open selection preferences');
    }
  }
}
