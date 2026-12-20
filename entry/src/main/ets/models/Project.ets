/**
 * Response item of `GET /api/project` (OpenCode Server 2.6.x).
 *
 * Derived from the OpenAPI 3.1 schema at `GET /openapi.json`
 * (`components.schemas.Project`):
 *   - required: id, canonical, time, sandboxes
 *   - optional: vcs, name, icon, commands
 * All other fields are `additionalProperties: false` on the server.
 */
export interface ProjectIcon {
  url?: string;
  override?: string;
  color?: string;
}

export interface ProjectCommands {
  start?: string;
}

export interface ProjectTime {
  created: number;
  updated: number;
  active: number;
  archived?: number;
}

export interface Project {
  id: string;
  canonical: string;
  vcs?: string;
  name?: string;
  icon?: ProjectIcon;
  commands?: ProjectCommands;
  time: ProjectTime;
  sandboxes: string[];
}

/**
 * Display name for a project: the server-provided `name` when present,
 * otherwise the last segment of the canonical directory (Windows and POSIX
 * separators are both handled). Returns '' when neither yields anything.
 */
export function projectDisplayName(project: Project): string {
  const name: string | undefined = project.name;
  if (name !== undefined && name.trim().length > 0) {
    return name.trim();
  }
  return lastPathSegment(project.canonical);
}

function lastPathSegment(path: string): string {
  let end: number = path.length;
  while (end > 0) {
    const ch: string = path.charAt(end - 1);
    if (ch === '/' || ch === '\\') {
      end--;
    } else {
      break;
    }
  }
  let start: number = end;
  while (start > 0) {
    const ch: string = path.charAt(start - 1);
    if (ch === '/' || ch === '\\') {
      break;
    }
    start--;
  }
  return path.substring(start, end).trim();
}
