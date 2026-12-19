/**
 * Response body of `GET /api/info` (OpenCode Server 2.6.x).
 *
 * `version` is the field observed in the verified 2.6.4 response
 * (`version: 2.6.4`). It is the only field the health check needs; re-check the
 * full schema against `GET /openapi.json` once a server is reachable or
 * OpenCode is upgraded (AGENTS.md rule 8).
 */
export interface ServerInfo {
  version?: string;
}
