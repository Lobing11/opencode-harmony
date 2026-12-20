import { describe, it, expect } from '@ohos/hypium';
import { Project, projectDisplayName } from '../main/ets/models/Project';
import { Session, sessionDisplayTitle } from '../main/ets/models/Session';
import { AssistantMessage, assistantToolParts } from '../main/ets/models/Message';
import { formatSessionTime } from '../main/ets/utils/DateTime';

function sampleProject(canonical: string): Project {
  return {
    id: 'project-1',
    canonical: canonical,
    time: { created: 1, updated: 2, active: 3 },
    sandboxes: []
  };
}

function sampleSession(title: string | undefined): Session {
  const session: Session = {
    id: 'ses_1',
    projectID: 'project-1',
    cost: 0,
    tokens: { input: 0, output: 0, reasoning: 0, cache: { read: 0, write: 0 } },
    time: { created: 1, updated: 2 },
    location: { directory: 'C:\\work\\demo' }
  };
  if (title !== undefined) {
    session.title = title;
  }
  return session;
}

export default function modelsTest() {
  describe('models', () => {
    it('prefers the trimmed project name when provided', 0, () => {
      const project: Project = sampleProject('C:\\work\\demo');
      project.name = '  Demo App  ';
      expect(projectDisplayName(project)).assertEqual('Demo App');
    });

    it('falls back to the last path segment for windows and posix paths', 0, () => {
      expect(projectDisplayName(sampleProject('C:\\work\\demo'))).assertEqual('demo');
      expect(projectDisplayName(sampleProject('/home/user/demo/'))).assertEqual('demo');
      expect(projectDisplayName(sampleProject('/'))).assertEqual('');
      expect(projectDisplayName(sampleProject(''))).assertEqual('');
    });

    it('trims the session title and tolerates a missing title', 0, () => {
      expect(sessionDisplayTitle(sampleSession('  My Chat  '))).assertEqual('My Chat');
      expect(sessionDisplayTitle(sampleSession('   '))).assertEqual('');
      expect(sessionDisplayTitle(sampleSession(undefined))).assertEqual('');
    });

    it('extracts tool parts from assistant content in order', 0, () => {
      const assistant: AssistantMessage = {
        id: 'msg_tools',
        type: 'assistant',
        time: { created: 1 },
        agent: 'build',
        model: { id: 'm', providerID: 'p' },
        content: [
          { type: 'tool', id: 'tool_1', name: 'read', state: { status: 'completed', input: {}, content: [] }, time: { created: 1 } },
          { type: 'text', text: 'answer' },
          { type: 'tool', id: 'tool_2', name: 'bash', state: { status: 'running', input: {}, metadata: {} }, time: { created: 2 } }
        ]
      };
      const tools = assistantToolParts(assistant);
      expect(tools.length).assertEqual(2);
      expect(tools[0].id).assertEqual('tool_1');
      expect(tools[1].name).assertEqual('bash');
    });

    it('formats valid timestamps and ignores empty values', 0, () => {
      expect(formatSessionTime(0)).assertEqual('');
      const formatted: string = formatSessionTime(1797727459606);
      expect(formatted.length).assertEqual(11);
      expect(formatted.charAt(2)).assertEqual('-');
      expect(formatted.charAt(5)).assertEqual(' ');
      expect(formatted.charAt(8)).assertEqual(':');
    });
  });
}
