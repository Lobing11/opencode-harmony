import { SessionModelRef } from './SessionModel';
import { SessionTokenUsage } from './Session';

/**
 * Event envelope streamed by `GET /api/event` (OpenCode Server 2.6.x).
 *
 * Derived from `GET /openapi.json` (`V2Event` and the `session.*` event
 * schemas). The SSE `data:` payload is the JSON of one ServerEvent; the live
 * server sends `data: {...}\n\n` frames plus `: heartbeat` comments and puts
 * the event name in `type` (there is no SSE `event:` line in practice).
 *
 * Events are server-wide; callers filter by `data.sessionID`. Only fields
 * consumed by M4 are typed here; unknown fields are ignored safely.
 */
export const EVENT_SERVER_CONNECTED: string = 'server.connected';
export const EVENT_SESSION_EXECUTION_STARTED: string = 'session.execution.started';
export const EVENT_SESSION_EXECUTION_SUCCEEDED: string = 'session.execution.succeeded';
export const EVENT_SESSION_EXECUTION_FAILED: string = 'session.execution.failed';
export const EVENT_SESSION_EXECUTION_INTERRUPTED: string = 'session.execution.interrupted';
export const EVENT_SESSION_STEP_STARTED: string = 'session.step.started';
export const EVENT_SESSION_STEP_ENDED: string = 'session.step.ended';
export const EVENT_SESSION_STEP_FAILED: string = 'session.step.failed';
export const EVENT_SESSION_RETRY_SCHEDULED: string = 'session.retry.scheduled';
export const EVENT_SESSION_TEXT_STARTED: string = 'session.text.started';
export const EVENT_SESSION_TEXT_DELTA: string = 'session.text.delta';
export const EVENT_SESSION_TEXT_ENDED: string = 'session.text.ended';
export const EVENT_SESSION_TOOL_INPUT_STARTED: string = 'session.tool.input.started';
export const EVENT_SESSION_TOOL_CALLED: string = 'session.tool.called';
export const EVENT_SESSION_TOOL_SUCCESS: string = 'session.tool.success';
export const EVENT_SESSION_TOOL_FAILED: string = 'session.tool.failed';
export const EVENT_SESSION_IDLE: string = 'session.idle';

/** `Session.StructuredError` used by failed execution/step/message payloads. */
export interface SessionStructuredError {
  type: string;
  message: string;
  status?: number;
  response?: SessionErrorResponse;
  retryAfterMs?: number;
}

export interface SessionErrorResponse {
  body: string;
}

/** `Tool.Content`: text or file content returned by a tool call. */
export interface ToolContentPart {
  type: string;
  text?: string;
}

export interface EventDurable {
  aggregateID: string;
  seq: number;
  version: number;
}

/**
 * Union of `data` fields for the session events consumed by the chat page
 * (`session.text.*`, `session.execution.*`, `session.step.*`, `session.tool.*`,
 * `session.retry.scheduled`, `session.idle`, `server.connected`).
 */
export interface SessionEventData {
  sessionID?: string;
  assistantMessageID?: string;
  ordinal?: number;
  delta?: string;
  text?: string;
  error?: SessionStructuredError;
  reason?: string;
  outcome?: string;
  finish?: string;
  rawFinish?: string;
  agent?: string;
  model?: SessionModelRef;
  stream?: string;
  /** Tool call id for `session.tool.*`. */
  id?: string;
  name?: string;
  input?: Record<string, Object>;
  content?: ToolContentPart[];
  metadata?: Record<string, Object>;
  executed?: boolean;
  tokens?: SessionTokenUsage;
  cost?: number;
  attempt?: number;
  at?: number;
}

export interface ServerEvent {
  id: string;
  type: string;
  created?: number;
  data?: SessionEventData;
  durable?: EventDurable;
}

/**
 * Parses one SSE `data:` payload. Returns undefined for non-JSON payloads or
 * payloads without a string `type`; never throws.
 */
export function parseServerEvent(raw: string): ServerEvent | undefined {
  if (raw.length === 0) {
    return undefined;
  }
  let parsed: ServerEvent;
  try {
    parsed = JSON.parse(raw) as ServerEvent;
  } catch (error) {
    return undefined;
  }
  if (parsed === null || parsed === undefined) {
    return undefined;
  }
  if (typeof parsed.type !== 'string' || parsed.type.length === 0) {
    return undefined;
  }
  return parsed;
}

/** Session id carried by an event, or '' when absent. */
export function eventSessionID(event: ServerEvent): string {
  const data: SessionEventData | undefined = event.data;
  if (data === undefined || data === null) {
    return '';
  }
  const sessionID: string | undefined = data.sessionID;
  return typeof sessionID === 'string' ? sessionID : '';
}

/** Structured error message ('' when the event carries none). */
export function eventErrorMessage(event: ServerEvent): string {
  const data: SessionEventData | undefined = event.data;
  if (data === undefined || data === null) {
    return '';
  }
  const error: SessionStructuredError | undefined = data.error;
  if (error === undefined || error === null) {
    return '';
  }
  const message: string | undefined = error.message;
  return typeof message === 'string' ? message : '';
}
