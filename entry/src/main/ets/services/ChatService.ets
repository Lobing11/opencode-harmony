import { OpenCodeClient } from '../network/OpenCodeClient';
import { EventStreamConnection, EventStreamListener } from '../network/EventStreamClient';
import { OpenCodeError, OpenCodeErrorKind } from '../network/OpenCodeError';
import { Message, MessagesResponse, PromptRequest, PromptResponse } from '../models/Message';

export const EVENTS_PATH: string = '/api/event';
export const MESSAGE_LIST_LIMIT: number = 50;
export const CHAT_TIMEOUT_MS: number = 15000;

/**
 * Newest messages of a session. `order=desc` returns the newest page first, so
 * long sessions still show the latest replies; `listMessages` reverses it into
 * chronological display order.
 */
export function buildMessageListPath(sessionID: string): string {
  return `/api/session/${encodeURIComponent(sessionID)}/message?order=desc&limit=${MESSAGE_LIST_LIMIT}`;
}

export function buildPromptPath(sessionID: string): string {
  return `/api/session/${encodeURIComponent(sessionID)}/prompt`;
}

/** Transport view used by ChatService; replaced by a fake in host tests. */
export interface ChatClient {
  getMessages(sessionID: string): Promise<MessagesResponse>;
  sendPrompt(sessionID: string, request: PromptRequest): Promise<PromptResponse>;
  openEvents(): EventStreamConnection;
}

class HttpChatClient implements ChatClient {
  private readonly client: OpenCodeClient;

  constructor(address: string, port: number, password: string) {
    this.client = new OpenCodeClient({
      address: address,
      port: port,
      password: password,
      connectTimeoutMs: CHAT_TIMEOUT_MS,
      readTimeoutMs: CHAT_TIMEOUT_MS
    });
  }

  async getMessages(sessionID: string): Promise<MessagesResponse> {
    return this.client.getJson<MessagesResponse>(buildMessageListPath(sessionID));
  }

  async sendPrompt(sessionID: string, request: PromptRequest): Promise<PromptResponse> {
    return this.client.postJson<PromptResponse>(buildPromptPath(sessionID), JSON.stringify(request));
  }

  openEvents(): EventStreamConnection {
    return this.client.openEventStream(EVENTS_PATH);
  }
}

function isValidMessage(message: Message): boolean {
  if (message === null || message === undefined) {
    return false;
  }
  return typeof message.id === 'string' && message.id.length > 0 &&
    typeof message.type === 'string' && message.type.length > 0;
}

/**
 * Chat transport services (M4): message history, prompt submission and the
 * server event stream. Prompt returns as soon as the message is queued; the
 * reply arrives through the event stream and the persisted messages endpoint.
 */
export class ChatService {
  private readonly client: ChatClient;

  constructor(client: ChatClient) {
    this.client = client;
  }

  static forServer(address: string, port: number, password: string): ChatService {
    return new ChatService(new HttpChatClient(address, port, password));
  }

  /** Returns the newest page of messages in chronological (oldest first) order. */
  async listMessages(sessionID: string): Promise<Message[]> {
    if (sessionID.length === 0) {
      throw new OpenCodeError(OpenCodeErrorKind.InvalidRequest, 'Session id is empty');
    }
    const response: MessagesResponse = await this.client.getMessages(sessionID);
    if (response === null || response === undefined || !Array.isArray(response.data)) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Messages response is missing data');
    }
    const newestFirst: Message[] = response.data;
    for (let index = 0; index < newestFirst.length; index++) {
      if (!isValidMessage(newestFirst[index])) {
        throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Message entry is missing required fields');
      }
    }
    const chronological: Message[] = [];
    for (let index = newestFirst.length - 1; index >= 0; index--) {
      chronological.push(newestFirst[index]);
    }
    return chronological;
  }

  async sendPrompt(sessionID: string, text: string): Promise<void> {
    if (sessionID.length === 0) {
      throw new OpenCodeError(OpenCodeErrorKind.InvalidRequest, 'Session id is empty');
    }
    const trimmed: string = text.trim();
    if (trimmed.length === 0) {
      throw new OpenCodeError(OpenCodeErrorKind.InvalidRequest, 'Prompt text is empty');
    }
    const request: PromptRequest = { text: trimmed };
    const response: PromptResponse = await this.client.sendPrompt(sessionID, request);
    if (response === null || response === undefined || response.data === null ||
      response.data === undefined || typeof response.data.id !== 'string' ||
      response.data.id.length === 0 || typeof response.data.sessionID !== 'string' ||
      response.data.sessionID.length === 0) {
      throw new OpenCodeError(OpenCodeErrorKind.Protocol, 'Prompt response is missing required fields');
    }
  }

  /** Starts `GET /api/event` and returns the connection handle for stop(). */
  openEvents(listener: EventStreamListener): EventStreamConnection {
    const connection: EventStreamConnection = this.client.openEvents();
    connection.start(listener);
    return connection;
  }
}
