import { SessionModelRef } from './SessionModel';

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

/** `Session.Message.Assistant.Tool`; `state` is the tool state variant. */
export interface MessageToolPart {
  type: 'tool';
  id: string;
  name: string;
  executed?: boolean;
  state: Record<string, Object>;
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

/** `SessionMessagesResponse`: paginated `{ data, cursor }`. */
export interface MessagesResponse {
  data: Message[];
  cursor: {
    previous: string | null;
    next: string | null;
  };
}
