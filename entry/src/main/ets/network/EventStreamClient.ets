import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { OpenCodeError, OpenCodeErrorKind, kindForHttpCode, kindForStatus } from './OpenCodeError';
import { SseFrame, SseParser } from './SseParser';
import {
  DEFAULT_RECONNECT_CONFIG,
  isReconnectable,
  ReconnectBackoff,
  ReconnectConfig,
  ReconnectDecision
} from './ReconnectBackoff';

/**
 * Callbacks of a single SSE subscription.
 *   - onEvent      every parsed frame (including server.connected)
 *   - onReconnecting  a retryable disconnect happened and a reconnect timer was
 *                  scheduled (attempt 1-based, exponential delay in ms)
 *   - onError      terminal failure (non-retryable HTTP status / config error);
 *                  no reconnect is scheduled
 */
export interface EventStreamListener {
  onEvent: (frame: SseFrame) => void;
  onReconnecting: (attempt: number, delayMs: number, errorKind: OpenCodeErrorKind, statusCode: number) => void;
  onError: (error: OpenCodeError) => void;
}

/** Lifecycle handle for one event stream. */
export interface EventStreamConnection {
  start(listener: EventStreamListener): void;
  stop(): void;
}

/**
 * SSE transport for `GET /api/event` with automatic reconnect (M5).
 *
 * Uses `HttpRequest.requestInStream` with `on('dataReceive')`, incremental
 * UTF-8 decoding and the incremental SseParser. `readTimeout` is 0 (no timeout).
 * On a retryable failure or unexpected stream end it schedules a reconnect with
 * exponential backoff (see ReconnectBackoff); the attempt counter resets once a
 * new connection receives data. Non-retryable failures (401/400/403/404/Config)
 * are delivered through `onError` without further retries. After `stop()` no
 * callback is delivered and any pending reconnect timer is cancelled.
 */
export class EventStreamClient implements EventStreamConnection {
  private readonly url: string;
  private readonly headers: Record<string, string>;
  private readonly connectTimeoutMs: number;
  private readonly backoff: ReconnectBackoff;
  private request: http.HttpRequest | undefined = undefined;
  private parser: SseParser | undefined = undefined;
  private decoder: util.TextDecoder | undefined = undefined;
  private listener: EventStreamListener | undefined = undefined;
  private isActive: boolean = false;
  private isDecoderFlushed: boolean = false;
  private requestSeq: number = 0;
  private reconnectTimer: number = -1;
  private connectionGotData: boolean = false;

  constructor(
    url: string,
    headers: Record<string, string>,
    connectTimeoutMs: number,
    backoffConfig?: ReconnectConfig
  ) {
    this.url = url;
    this.headers = headers;
    this.connectTimeoutMs = connectTimeoutMs;
    this.backoff = new ReconnectBackoff(backoffConfig === undefined ? DEFAULT_RECONNECT_CONFIG : backoffConfig);
  }

  start(listener: EventStreamListener): void {
    if (this.isActive) {
      return;
    }
    this.listener = listener;
    this.isActive = true;
    this.backoff.reset();
    this.openRequest();
  }

  stop(): void {
    this.isActive = false;
    this.listener = undefined;
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    this.detachRequest();
  }

  private openRequest(): void {
    if (!this.isActive) {
      return;
    }
    this.detachRequest();
    const seq: number = this.requestSeq;
    this.parser = new SseParser();
    this.decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    this.isDecoderFlushed = false;
    this.connectionGotData = false;

    const request: http.HttpRequest = http.createHttp();
    this.request = request;

    request.on('dataReceive', (chunk: ArrayBuffer): void => {
      if (this.isActive && seq === this.requestSeq) {
        this.handleChunk(chunk);
      }
    });
    request.on('dataEnd', (): void => {
      if (this.isActive && seq === this.requestSeq) {
        this.flushDecoder();
      }
    });

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: this.headers,
      connectTimeout: this.connectTimeoutMs,
      readTimeout: 0,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false
    };
    request.requestInStream(this.url, options).then((statusCode: number): void => {
      if (this.isActive && seq === this.requestSeq) {
        this.handleStreamEnd(statusCode);
      }
    }).catch((error: BusinessError): void => {
      if (this.isActive && seq === this.requestSeq) {
        this.handleStreamFailure(error);
      }
    });
  }

  private handleChunk(chunk: ArrayBuffer): void {
    if (!this.isActive) {
      return;
    }
    const decoder: util.TextDecoder | undefined = this.decoder;
    const parser: SseParser | undefined = this.parser;
    if (decoder === undefined || parser === undefined) {
      return;
    }
    if (!this.connectionGotData) {
      this.connectionGotData = true;
      this.backoff.reset();
    }
    let text: string = '';
    try {
      text = decoder.decodeToString(new Uint8Array(chunk), { stream: true });
    } catch (error) {
      this.handleDisconnect(
        OpenCodeErrorKind.Protocol,
        0,
        new OpenCodeError(OpenCodeErrorKind.Protocol, 'Failed to decode the event stream')
      );
      return;
    }
    if (text.length === 0) {
      return;
    }
    const frames: SseFrame[] = parser.append(text);
    this.emitFrames(frames);
  }

  private flushDecoder(): void {
    if (!this.isActive || this.isDecoderFlushed) {
      return;
    }
    this.isDecoderFlushed = true;
    const decoder: util.TextDecoder | undefined = this.decoder;
    const parser: SseParser | undefined = this.parser;
    if (decoder === undefined || parser === undefined) {
      return;
    }
    try {
      const tail: string = decoder.decodeToString(new Uint8Array(0), { stream: false });
      if (tail.length > 0) {
        const tailFrames: SseFrame[] = parser.append(tail);
        this.emitFrames(tailFrames);
      }
    } catch (error) {
      // Trailing bytes could not be decoded; frames already delivered remain valid.
    }
    if (!this.isActive) {
      return;
    }
    const finalFrames: SseFrame[] = parser.finish();
    this.emitFrames(finalFrames);
  }

  private emitFrames(frames: SseFrame[]): void {
    for (let index = 0; index < frames.length; index++) {
      if (!this.isActive) {
        return;
      }
      const listener: EventStreamListener | undefined = this.listener;
      if (listener === undefined) {
        return;
      }
      listener.onEvent(frames[index]);
    }
  }

  private handleStreamEnd(statusCode: number): void {
    if (!this.isActive) {
      return;
    }
    this.flushDecoder();
    if (!this.isActive) {
      return;
    }
    if (statusCode >= 400) {
      const kind: OpenCodeErrorKind = kindForStatus(statusCode);
      this.handleDisconnect(
        kind,
        statusCode,
        new OpenCodeError(kind, `Event stream failed with HTTP ${statusCode}`, statusCode)
      );
      return;
    }
    // A clean end is still a disconnect for a long-lived event stream.
    this.handleDisconnect(OpenCodeErrorKind.Connection, statusCode, undefined);
  }

  private handleStreamFailure(error: BusinessError): void {
    if (!this.isActive) {
      return;
    }
    this.flushDecoder();
    if (!this.isActive) {
      return;
    }
    const code: number = error.code;
    const message: string = error.message !== undefined && error.message !== ''
      ? error.message
      : 'Event stream request failed';
    const kind: OpenCodeErrorKind = kindForHttpCode(code);
    this.handleDisconnect(kind, 0, new OpenCodeError(kind, message));
  }

  private handleDisconnect(kind: OpenCodeErrorKind, statusCode: number, error: OpenCodeError | undefined): void {
    if (!this.isActive) {
      return;
    }
    this.detachRequest();
    if (!isReconnectable(kind, statusCode)) {
      const listener: EventStreamListener | undefined = this.listener;
      this.isActive = false;
      this.listener = undefined;
      if (listener !== undefined) {
        const terminal: OpenCodeError = error !== undefined
          ? error
          : new OpenCodeError(kind, 'Event stream failed', statusCode);
        listener.onError(terminal);
      }
      return;
    }
    const decision: ReconnectDecision = this.backoff.next();
    const listener: EventStreamListener | undefined = this.listener;
    if (listener !== undefined) {
      listener.onReconnecting(decision.attempt, decision.delayMs, kind, statusCode);
    }
    if (!this.isActive) {
      return;
    }
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (this.isActive) {
        this.openRequest();
      }
    }, decision.delayMs);
  }

  private detachRequest(): void {
    this.requestSeq += 1;
    const request: http.HttpRequest | undefined = this.request;
    this.request = undefined;
    this.parser = undefined;
    this.decoder = undefined;
    if (request === undefined) {
      return;
    }
    try {
      request.off('dataReceive');
      request.off('dataEnd');
      request.destroy();
    } catch (error) {
      // The request may already be destroyed after a transport failure.
    }
  }
}
