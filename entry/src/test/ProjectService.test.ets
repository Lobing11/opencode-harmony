import { describe, it, expect } from '@ohos/hypium';
import { OpenCodeError, OpenCodeErrorKind } from '../main/ets/network/OpenCodeError';
import { Project } from '../main/ets/models/Project';
import { ProjectClient, ProjectService, PROJECTS_PATH } from '../main/ets/services/ProjectService';

function makeProject(id: string): Project {
  return {
    id: id,
    canonical: 'C:\\work\\' + id,
    time: { created: 1, updated: 2, active: 3 },
    sandboxes: []
  };
}

class FakeProjectClient implements ProjectClient {
  projects: Project[] = [];
  badShape: boolean = false;
  error: OpenCodeError | undefined = undefined;

  async getProjects(): Promise<Project[]> {
    if (this.error !== undefined) {
      throw this.error;
    }
    if (this.badShape) {
      const parsed: Project[] = JSON.parse('{}') as Project[];
      return parsed;
    }
    return this.projects;
  }
}

async function errorKindFor(service: ProjectService): Promise<OpenCodeErrorKind | undefined> {
  try {
    await service.listProjects();
    return undefined;
  } catch (error) {
    if (error instanceof OpenCodeError) {
      return error.kind;
    }
    return OpenCodeErrorKind.Unknown;
  }
}

export default function projectServiceTest() {
  describe('projectService', () => {
    it('targets GET /api/project', 0, () => {
      expect(PROJECTS_PATH).assertEqual('/api/project');
    });

    it('returns the projects from the transport', 0, async () => {
      const client: FakeProjectClient = new FakeProjectClient();
      client.projects = [makeProject('a'), makeProject('b')];
      const service: ProjectService = new ProjectService(client);
      const projects: Project[] = await service.listProjects();
      expect(projects.length).assertEqual(2);
      expect(projects[0].id).assertEqual('a');
      expect(projects[1].canonical).assertEqual('C:\\work\\b');
    });

    it('accepts an empty project list', 0, async () => {
      const service: ProjectService = new ProjectService(new FakeProjectClient());
      const projects: Project[] = await service.listProjects();
      expect(projects.length).assertEqual(0);
    });

    it('rejects a non-array response as a protocol error', 0, async () => {
      const client: FakeProjectClient = new FakeProjectClient();
      client.badShape = true;
      const kind: OpenCodeErrorKind | undefined = await errorKindFor(new ProjectService(client));
      expect(kind).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('rejects entries missing id or canonical', 0, async () => {
      const client: FakeProjectClient = new FakeProjectClient();
      client.projects = [{ id: '', canonical: '', time: { created: 1, updated: 2, active: 3 }, sandboxes: [] }];
      const kind: OpenCodeErrorKind | undefined = await errorKindFor(new ProjectService(client));
      expect(kind).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('propagates transport errors unchanged', 0, async () => {
      const client: FakeProjectClient = new FakeProjectClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.Unauthorized, '401', 401);
      const kind: OpenCodeErrorKind | undefined = await errorKindFor(new ProjectService(client));
      expect(kind).assertEqual(OpenCodeErrorKind.Unauthorized);
    });
  });
}
