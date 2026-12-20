/**
 * Cross-page UI state for M3: the selected project and session.
 *
 * Holds only non-secret identifiers and display hints; the server password
 * never enters this store (AGENTS.md rule 5). Persistence across a process
 * kill is handled by AppStateStore + preferences.
 */
@ObservedV2
export class AppState {
  @Trace selectedProjectID: string = '';
  @Trace selectedProjectName: string = '';
  @Trace selectedProjectCanonical: string = '';
  @Trace selectedSessionID: string = '';
}

const SHARED_STATE: AppState = new AppState();

/** Process-wide instance shared by pages. */
export function getAppState(): AppState {
  return SHARED_STATE;
}
