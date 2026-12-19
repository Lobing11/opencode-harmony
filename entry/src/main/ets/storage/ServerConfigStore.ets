/**
 * Persistence boundary for the OpenCode Server settings (M1-4).
 *
 * Two backends because the data has two sensitivity levels:
 *   - address / port  -> preferences (plain, non-secret)
 *   - password        -> Asset Store Kit (system-managed encryption)
 *
 * The backends are interfaces so the orchestration below can be verified in
 * host-side unit tests without the device runtime. Real implementations live in
 * ServerPreferences.ets and CredentialStore.ets.
 */
export interface ServerConfigValues {
  address: string;
  port: number;
}

export interface ConfigPreferences {
  read(): Promise<ServerConfigValues>;
  write(values: ServerConfigValues): Promise<void>;
}

export interface ConfigCredentials {
  save(password: string): Promise<void>;
  load(): Promise<string>;
}

export interface StoredServerConfig {
  address: string;
  port: number;
  password: string;
}

/**
 * Reads and writes one server configuration across both backends.
 * The password never goes through preferences (AGENTS.md rule 5).
 */
export class ServerConfigStore {
  private readonly preferences: ConfigPreferences;
  private readonly credentials: ConfigCredentials;

  constructor(preferences: ConfigPreferences, credentials: ConfigCredentials) {
    this.preferences = preferences;
    this.credentials = credentials;
  }

  async load(): Promise<StoredServerConfig> {
    const values: ServerConfigValues = await this.preferences.read();
    const password: string = await this.credentials.load();
    return {
      address: values.address,
      port: values.port,
      password: password
    };
  }

  async save(address: string, port: number, password: string): Promise<void> {
    // No cross-store transaction is available. Write the secret first so a
    // failed credential write never leaves a new address paired with an old
    // password unexpectedly; a preferences failure is still surfaced to the UI.
    await this.credentials.save(password);
    await this.preferences.write({ address: address, port: port });
  }
}
