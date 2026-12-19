/**
 * Response body of `GET /api/info` (OpenCode Server 2.6.x).
 *
 * Derived from the OpenAPI 3.1 schema at `GET /openapi.json`
 * (`components.schemas.ServerInfo`) and `@opencode/protocol@2.6.4`
 * (`dist/groups/server.d.ts`):
 *   - required: version, pid, urls, paths
 *   - optional: hostname, capabilities (nullable per the OpenAPI schema)
 *
 * The health check only consumes `version`; the remaining fields are typed so
 * later features reuse the verified shape instead of guessing (AGENTS.md
 * rule 8). Re-check after every OpenCode upgrade.
 */
export interface ServerPaths {
  tmp: string;
}

export interface ServerCapabilities {
  persistentPty?: boolean;
}

export interface ServerInfo {
  version: string;
  pid: number;
  hostname?: string | null;
  urls: string[];
  paths: ServerPaths;
  capabilities?: ServerCapabilities | null;
}
