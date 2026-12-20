import { describe, it, expect } from '@ohos/hypium';
import { AppState } from '../main/ets/store/AppState';
import { AppStateStore, SelectionPersistence, StoredSelection } from '../main/ets/store/AppStateStore';

class MemorySelectionPersistence implements SelectionPersistence {
  stored: StoredSelection = { projectID: '', sessionID: '' };
  writeCount: number = 0;
  failWrite: boolean = false;

  async read(): Promise<StoredSelection> {
    return { projectID: this.stored.projectID, sessionID: this.stored.sessionID };
  }

  async write(selection: StoredSelection): Promise<void> {
    if (this.failWrite) {
      throw new Error('selection write failed');
    }
    this.stored = { projectID: selection.projectID, sessionID: selection.sessionID };
    this.writeCount += 1;
  }
}

export default function appStateStoreTest() {
  describe('appStateStore', () => {
    it('restores persisted project and session ids into app state', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      persistence.stored = { projectID: 'p1', sessionID: 'ses_1' };
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      await store.restore();
      expect(state.selectedProjectID).assertEqual('p1');
      expect(state.selectedSessionID).assertEqual('ses_1');
    });

    it('selecting a project clears the previous session selection and persists', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      persistence.stored = { projectID: 'old', sessionID: 'ses_old' };
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      await store.restore();
      await store.selectProject('p2', 'Demo', 'C:\\work\\demo');
      expect(state.selectedProjectID).assertEqual('p2');
      expect(state.selectedProjectName).assertEqual('Demo');
      expect(state.selectedProjectCanonical).assertEqual('C:\\work\\demo');
      expect(state.selectedSessionID).assertEqual('');
      expect(persistence.stored.projectID).assertEqual('p2');
      expect(persistence.stored.sessionID).assertEqual('');
      expect(persistence.writeCount).assertEqual(1);
    });

    it('selecting a session keeps the project and persists both ids', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      await store.selectProject('p1', 'Demo', 'C:\\work\\demo');
      await store.selectSession('ses_42');
      expect(state.selectedSessionID).assertEqual('ses_42');
      expect(persistence.stored.projectID).assertEqual('p1');
      expect(persistence.stored.sessionID).assertEqual('ses_42');
    });

    it('clears only the session when the selected session disappeared', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      await store.selectProject('p1', 'Demo', 'C:\\work\\demo');
      await store.selectSession('ses_gone');
      await store.clearSession();
      expect(state.selectedProjectID).assertEqual('p1');
      expect(state.selectedSessionID).assertEqual('');
      expect(persistence.stored.projectID).assertEqual('p1');
      expect(persistence.stored.sessionID).assertEqual('');
    });

    it('clears both ids when the selected project disappeared', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      persistence.stored = { projectID: 'p_gone', sessionID: 'ses_gone' };
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      await store.restore();
      await store.clearSelection();
      expect(state.selectedProjectID).assertEqual('');
      expect(state.selectedProjectName).assertEqual('');
      expect(state.selectedProjectCanonical).assertEqual('');
      expect(state.selectedSessionID).assertEqual('');
      expect(persistence.stored.projectID).assertEqual('');
      expect(persistence.stored.sessionID).assertEqual('');
    });

    it('keeps in-memory state updated even when persisting fails', 0, async () => {
      const persistence: MemorySelectionPersistence = new MemorySelectionPersistence();
      persistence.failWrite = true;
      const state: AppState = new AppState();
      const store: AppStateStore = new AppStateStore(persistence, state);
      let failed: boolean = false;
      try {
        await store.selectProject('p1', 'Demo', 'C:\\work\\demo');
      } catch (error) {
        failed = true;
      }
      expect(failed).assertTrue();
      expect(state.selectedProjectID).assertEqual('p1');
    });
  });
}
