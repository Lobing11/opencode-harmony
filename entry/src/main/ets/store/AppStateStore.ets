import { AppState } from './AppState';

export interface StoredSelection {
  projectID: string;
  sessionID: string;
}

/**
 * Preferences boundary for the selected project/session. Injected so the
 * orchestration can be verified in host-side unit tests.
 */
export interface SelectionPersistence {
  read(): Promise<StoredSelection>;
  write(selection: StoredSelection): Promise<void>;
}

/**
 * Coordinates the current project/session between the in-memory AppState
 * (cross-page UI state) and preferences (survives a process kill).
 *
 * Selecting a project clears the previous session selection; selecting a
 * session keeps the current project. State is updated before the write so the
 * UI stays consistent even if persisting fails (the caller surfaces that).
 */
export class AppStateStore {
  private readonly persistence: SelectionPersistence;
  private readonly state: AppState;

  constructor(persistence: SelectionPersistence, state: AppState) {
    this.persistence = persistence;
    this.state = state;
  }

  async restore(): Promise<void> {
    const stored: StoredSelection = await this.persistence.read();
    this.state.selectedProjectID = stored.projectID;
    this.state.selectedSessionID = stored.sessionID;
    if (stored.projectID.length === 0) {
      this.state.selectedProjectName = '';
      this.state.selectedProjectCanonical = '';
    }
  }

  async selectProject(projectID: string, projectName: string, canonical: string): Promise<void> {
    this.state.selectedProjectID = projectID;
    this.state.selectedProjectName = projectName;
    this.state.selectedProjectCanonical = canonical;
    this.state.selectedSessionID = '';
    await this.persist();
  }

  async selectSession(sessionID: string): Promise<void> {
    this.state.selectedSessionID = sessionID;
    await this.persist();
  }

  async clearSession(): Promise<void> {
    this.state.selectedSessionID = '';
    await this.persist();
  }

  async clearSelection(): Promise<void> {
    this.state.selectedProjectID = '';
    this.state.selectedProjectName = '';
    this.state.selectedProjectCanonical = '';
    this.state.selectedSessionID = '';
    await this.persist();
  }

  private async persist(): Promise<void> {
    await this.persistence.write({
      projectID: this.state.selectedProjectID,
      sessionID: this.state.selectedSessionID
    });
  }
}
