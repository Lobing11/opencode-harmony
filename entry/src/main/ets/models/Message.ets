import { SessionModelRef } from './SessionModel';
import { SessionStructuredError, ToolContentPart } from './ServerEvent';

/**
 * `Session.Message.Info` from `GET /api/session/{sessionID}/message`.
 *
 * Derived from `components.schemas.Session.Message.*` in `GET /openapi.json`.
 * M3 only defines the types needed by later chat work; parsing and rendering
 * are M4. The main variants are modelled as a discriminated union on `type`.
 */
export interface MessageTime {
  created: number;
  completed?: number;
  firstToken?: number;
  streamed?: number;
}

/** `Session.Message.Assistant.Text` and `.Reasoning`. */
export interface MessageTextPart {
  type: 'text' | 'reasoning';
  text: string;
}

export interface ToolStateStreaming {
  status: 'streaming';
  input: string;
}

export interface ToolStateRunning {
  status: 'running';
  input: Record<string, Object>;
  metadata: Record<string, Object>;
}

export interface ToolStateCompleted {
  status: 'completed';
  input: Record<string, Object>;
  content: ToolContentPart[];
  metadata?: Record<string, Object>;
}

export interface ToolStateError {
  status: 'error';
  input: Record<string, Object>;
  error: SessionStructuredError;
  content?: ToolContentPart[];
  metadata?: Record<string, Object>;
}

/** `Session.Message.ToolState.*`. */
export type MessageToolState = ToolStateStreaming | ToolStateRunning | ToolStateCompleted | ToolStateError;

/** `Session.Message.Assistant.Tool`: one persisted tool call inside an assistant message. */
export interface MessageToolPart {
  type: 'tool';
  id: string;
  name: string;
  executed?: boolean;
  state: MessageToolState;
  time: MessageTime;
}

export type MessageContentPart = MessageTextPart | MessageToolPart;

/** `Session.Message.User` (`type: "user"`). */
export interface UserMessage {
  id: string;
  type: 'user';
  time: MessageTime;
  text: string;
}

/** `Session.Message.Assistant` (`type: "assistant"`). */
export interface AssistantMessage {
  id: string;
  type: 'assistant';
  time: MessageTime;
  agent: string;
  model: SessionModelRef;
  content: MessageContentPart[];
  finish?: string;
}

/** `Session.Message.System` (`type: "system"`). */
export interface SystemMessage {
  id: string;
  type: 'system';
  time: MessageTime;
  text: string;
  description?: string;
}

/** `Session.Message.Synthetic` (`type: "synthetic"`). */
export interface SyntheticMessage {
  id: string;
  type: 'synthetic';
  time: MessageTime;
  text: string;
  description?: string;
}

/** `Session.Message.Idle` (`type: "idle"`). */
export interface IdleMessage {
  id: string;
  type: 'idle';
  time: MessageTime;
  outcome: string;
}

export type Message = UserMessage | AssistantMessage | SystemMessage | SyntheticMessage | IdleMessage;

/** Opaque cursor pair of the paginated message list. */
export interface MessageCursor {
  previous: string | null;
  next: string | null;
}

/** `SessionMessagesResponse`: paginated `{ data, cursor }`. */
export interface MessagesResponse {
  data: Message[];
  cursor: MessageCursor;
}

/** Body of `POST /api/session/{sessionID}/prompt` (only `text` is used). */
export interface PromptRequest {
  text: string;
}

/** `Session.Inbox.UserPayload`. */
export interface PromptInboxPayload {
  text: string;
}

/** `Session.Inbox.User`, returned as the prompt ACK while the reply streams elsewhere. */
export interface PromptInboxItem {
  id: string;
  sessionID: string;
  time: MessageTime;
  type: string;
  payload: PromptInboxPayload;
  delivery: string;
}

/** `POST /api/session/{sessionID}/prompt` response wrapper. */
export interface PromptResponse {
  data: PromptInboxItem;
}

/**
 * Concatenated `text` content parts of an assistant message. Reasoning and tool
 * parts are not rendered in the M4 text bubble.
 */
export function assistantMessageText(message: AssistantMessage): string {
  const texts: string[] = [];
  for (let index = 0; index < message.content.length; index++) {
    const part: MessageContentPart = message.content[index];
    if (part.type === 'text') {
      texts.push(part.text);
    }
  }
  return texts.join('');
}

/** Tool parts of an assistant message, in content order. */
export function assistantToolParts(message: AssistantMessage): MessageToolPart[] {
  const tools: MessageToolPart[] = [];
  for (let index = 0; index < message.content.length; index++) {
    const part: MessageContentPart = message.content[index];
    if (part.type === 'tool') {
      tools.push(part);
    }
  }
  return tools;
}
