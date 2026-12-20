import { describe, it, expect } from '@ohos/hypium';
import { OpenCodeError, OpenCodeErrorKind } from '../main/ets/network/OpenCodeError';
import { ToolContentPart } from '../main/ets/models/ServerEvent';
import { EventStreamConnection, EventStreamListener } from '../main/ets/network/EventStreamClient';
import { assistantMessageText, Message, MessageContentPart, MessagesResponse, PromptRequest, PromptResponse, ToolStateCompleted } from '../main/ets/models/Message';
import {
  buildMessageListPath,
  buildPromptPath,
  ChatClient,
  ChatService,
  EVENTS_PATH,
  MESSAGE_LIST_LIMIT
} from '../main/ets/services/ChatService';

function makeUserMessage(id: string, text: string): Message {
  return { id: id, type: 'user', time: { created: 1 }, text: text };
}

function makeAssistantMessage(id: string, text: string): Message {
  return {
    id: id,
    type: 'assistant',
    time: { created: 2 },
    agent: 'build',
    model: { id: 'big-pickle', providerID: 'opencode' },
    content: [{ type: 'text', text: text }]
  };
}

class NoopConnection implements EventStreamConnection {
  start(listener: EventStreamListener): void {
    // No events in host tests.
  }

  stop(): void {
    // Nothing to release.
  }
}

class FakeChatClient implements ChatClient {
  response: MessagesResponse = { data: [], cursor: { previous: null, next: null } };
  promptResponse: PromptResponse = {
    data: {
      id: 'msg_ack',
      sessionID: 'ses_1',
      time: { created: 1 },
      type: 'user',
      payload: { text: 'hi' },
      delivery: 'steer'
    }
  };
  badMessagesShape: boolean = false;
  badPromptShape: boolean = false;
  error: OpenCodeError | undefined = undefined;
  lastMessagesSessionID: string = '';
  lastPromptSessionID: string = '';
  lastPromptRequest: PromptRequest | undefined = undefined;

  async getMessages(sessionID: string): Promise<MessagesResponse> {
    this.lastMessagesSessionID = sessionID;
    if (this.error !== undefined) {
      throw this.error;
    }
    if (this.badMessagesShape) {
      const parsed: MessagesResponse = JSON.parse('{}') as MessagesResponse;
      return parsed;
    }
    return this.response;
  }

  async sendPrompt(sessionID: string, request: PromptRequest): Promise<PromptResponse> {
    this.lastPromptSessionID = sessionID;
    this.lastPromptRequest = request;
    if (this.error !== undefined) {
      throw this.error;
    }
    if (this.badPromptShape) {
      const parsed: PromptResponse = JSON.parse('{}') as PromptResponse;
      return parsed;
    }
    return this.promptResponse;
  }

  openEvents(): EventStreamConnection {
    return new NoopConnection();
  }
}

async function listErrorKind(client: ChatClient): Promise<OpenCodeErrorKind | undefined> {
  try {
    await new ChatService(client).listMessages('ses_1');
    return undefined;
  } catch (error) {
    if (error instanceof OpenCodeError) {
      return error.kind;
    }
    return OpenCodeErrorKind.Unknown;
  }
}

async function promptErrorKind(client: ChatClient, text: string): Promise<OpenCodeErrorKind | undefined> {
  try {
    await new ChatService(client).sendPrompt('ses_1', text);
    return undefined;
  } catch (error) {
    if (error instanceof OpenCodeError) {
      return error.kind;
    }
    return OpenCodeErrorKind.Unknown;
  }
}

export default function chatServiceTest() {
  describe('chatService', () => {
    it('builds encoded message and prompt paths', 0, () => {
      expect(EVENTS_PATH).assertEqual('/api/event');
      expect(MESSAGE_LIST_LIMIT).assertEqual(50);
      expect(buildMessageListPath('ses_1')).assertEqual('/api/session/ses_1/message?order=desc&limit=50');
      expect(buildMessageListPath('a/b c')).assertEqual('/api/session/a%2Fb%20c/message?order=desc&limit=50');
      expect(buildPromptPath('ses_1')).assertEqual('/api/session/ses_1/prompt');
      expect(buildPromptPath('a/b c')).assertEqual('/api/session/a%2Fb%20c/prompt');
    });

    it('lists newest-first messages as chronological order', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      client.response = {
        data: [makeAssistantMessage('msg_2', 'reply'), makeUserMessage('msg_1', 'hello')],
        cursor: { previous: null, next: null }
      };
      const messages: Message[] = await new ChatService(client).listMessages('ses_1');
      expect(client.lastMessagesSessionID).assertEqual('ses_1');
      expect(messages.length).assertEqual(2);
      expect(messages[0].id).assertEqual('msg_1');
      expect(messages[1].id).assertEqual('msg_2');
    });

    it('rejects a malformed messages response or entry', 0, async () => {
      const badShape: FakeChatClient = new FakeChatClient();
      badShape.badMessagesShape = true;
      expect(await listErrorKind(badShape)).assertEqual(OpenCodeErrorKind.Protocol);

      const badEntry: FakeChatClient = new FakeChatClient();
      badEntry.response = { data: [makeUserMessage('', 'x')], cursor: { previous: null, next: null } };
      expect(await listErrorKind(badEntry)).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('sends a trimmed prompt text and accepts the inbox ACK', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      await new ChatService(client).sendPrompt('ses_1', '  hello world  ');
      expect(client.lastPromptSessionID).assertEqual('ses_1');
      const request: PromptRequest | undefined = client.lastPromptRequest;
      expect(request !== undefined).assertTrue();
      if (request !== undefined) {
        expect(request.text).assertEqual('hello world');
      }
    });

    it('rejects empty prompt text without calling the transport', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      expect(await promptErrorKind(client, '   ')).assertEqual(OpenCodeErrorKind.InvalidRequest);
      expect(client.lastPromptRequest === undefined).assertTrue();
    });

    it('rejects a malformed prompt response', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      client.badPromptShape = true;
      expect(await promptErrorKind(client, 'hello')).assertEqual(OpenCodeErrorKind.Protocol);
    });

    it('propagates transport errors unchanged', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      client.error = new OpenCodeError(OpenCodeErrorKind.Unauthorized, 'HTTP 401', 401);
      expect(await listErrorKind(client)).assertEqual(OpenCodeErrorKind.Unauthorized);
      expect(await promptErrorKind(client, 'hello')).assertEqual(OpenCodeErrorKind.Unauthorized);
    });

    it('concatenates assistant text parts and ignores tool parts', 0, async () => {
      const client: FakeChatClient = new FakeChatClient();
      const emptyInput: Record<string, Object> = {};
      const emptyContent: ToolContentPart[] = [];
      const toolState: ToolStateCompleted = {
        status: 'completed',
        input: emptyInput,
        content: emptyContent
      };
      const toolPart: MessageContentPart = {
        type: 'tool',
        id: 'tool_1',
        name: 'read',
        state: toolState,
        time: { created: 1 }
      };
      const firstText: MessageContentPart = { type: 'text', text: 'Hello ' };
      const secondText: MessageContentPart = { type: 'text', text: 'world' };
      const parts: MessageContentPart[] = [toolPart, firstText, secondText];
      const message: Message = {
        id: 'msg_3',
        type: 'assistant',
        time: { created: 1 },
        agent: 'build',
        model: { id: 'm', providerID: 'p' },
        content: parts
      };
      client.response = { data: [message], cursor: { previous: null, next: null } };
      const messages: Message[] = await new ChatService(client).listMessages('ses_1');
      expect(messages.length).assertEqual(1);
      if (messages[0].type === 'assistant') {
        expect(assistantMessageText(messages[0])).assertEqual('Hello world');
      }
    });
  });
}
