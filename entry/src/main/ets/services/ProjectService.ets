import { OpenCodeClient } from '../network/OpenCodeClient';
import { OpenCodeError, OpenCodeErrorKind } from '../network/OpenCodeError';
import { Project } from '../models/Project';

export const PROJECTS_PATH: string = '/api/project';
export const CATALOG_TIMEOUT_MS: number = 8000;

/**
 * Transport view used by ProjectService; a fake can replace it in host tests.
 */
export interface ProjectClient {
  getProjects(): Promise<Project[]>;
}

class HttpProjectClient implements ProjectClient {
  private readonly client: OpenCodeClient;

  constructor(address: string, port: number, password: string) {
    this.client = new OpenCodeClient({
      address: address,
      port: port,
      password: password,
      connectTimeoutMs: CATALOG_TIMEOUT_MS,
      readTimeoutMs: CATALOG_TIMEOUT_MS
    });
  }

  async getProjects(): Promise<Project[]> {
    return this.client.getJson<Project[]>(PROJECTS_PATH);
  }
}

function isValidProject(project: Project): boolean {
  return typeof project.id === 'string' && project.id.length > 0 &&
    typeof project.canonical === 'string' && project.canonical.length > 0 &&
    typeof project.time === 'object' && project.time !== null;
}

/**
 * Business methods for `GET /api/project` (M3).
 * Fetches the project list and rejects responses that do not match the shape
 * the UI depends on (AGENTS.md rule 8).
 */
export class ProjectService {
  private readonly client: ProjectClient;

  constructor(client: ProjectClient) {
    this.client = client;
  }

  static forServer(address: string, port: number, password: string): ProjectService {
    return new ProjectService(new HttpProjectClient(address, port, password));
  }

  async listProjects(): Promise<Project[]> {
    const projects: Project[] = await this.client.getProjects();
    if (!Array.isArray(projects)) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Projects response is not an array');
    }
    for (let index = 0; index < projects.length; index++) {
      const project: Project | null | undefined = projects[index];
      if (project === null || project === undefined || !isValidProject(project)) {
        throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Project entry is missing required fields');
      }
    }
    return projects;
  }
}
