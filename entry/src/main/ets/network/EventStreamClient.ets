import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { OpenCodeError, OpenCodeErrorKind, kindForHttpCode, kindForStatus } from './OpenCodeError';
import { SseFrame, SseParser } from './SseParser';

/**
 * Callbacks of a single SSE subscription. All fields are function types so
 * callers can provide an object literal; callbacks must never throw.
 */
export interface EventStreamListener {
  onEvent: (frame: SseFrame) => void;
  onClosed: (statusCode: number) => void;
  onError: (error: OpenCodeError) => void;
}

/** Lifecycle handle for one event stream. */
export interface EventStreamConnection {
  start(listener: EventStreamListener): void;
  stop(): void;
}

/**
 * SSE transport for `GET /api/event` (M4).
 *
 * Uses `HttpRequest.requestInStream` with `on('dataReceive')`. Chunks are
 * decoded incrementally as UTF-8 (multi-byte characters may be split across
 * chunks) and fed to the incremental SseParser. The stream is long-lived, so
 * `readTimeout` is 0 (no timeout; documented in @ohos.net.http.d.ts API 26).
 *
 * After `stop()`, no callback is delivered even if the pending request promise
 * later resolves or rejects. HTTP status errors (401/404/...) and transport
 * failures are surfaced as typed OpenCodeError values through `onError`.
 */
export class EventStreamClient implements EventStreamConnection {
  private readonly url: string;
  private readonly headers: Record<string, string>;
  private readonly connectTimeoutMs: number;
  private request: http.HttpRequest | undefined = undefined;
  private parser: SseParser | undefined = undefined;
  private decoder: util.TextDecoder | undefined = undefined;
  private listener: EventStreamListener | undefined = undefined;
  private isActive: boolean = false;
  private isDecoderFlushed: boolean = false;

  constructor(url: string, headers: Record<string, string>, connectTimeoutMs: number) {
    this.url = url;
    this.headers = headers;
    this.connectTimeoutMs = connectTimeoutMs;
  }

  start(listener: EventStreamListener): void {
    if (this.isActive) {
      return;
    }
    this.listener = listener;
    this.parser = new SseParser();
    this.decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    this.isActive = true;
    this.isDecoderFlushed = false;

    const request: http.HttpRequest = http.createHttp();
    this.request = request;

    request.on('dataReceive', (chunk: ArrayBuffer): void => {
      this.handleChunk(chunk);
    });
    request.on('dataEnd', (): void => {
      this.flushDecoder();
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
      this.handleStreamEnd(statusCode);
    }).catch((error: BusinessError): void => {
      this.handleStreamFailure(error);
    });
  }

  stop(): void {
    if (!this.isActive && this.request === undefined) {
      return;
    }
    this.isActive = false;
    this.listener = undefined;
    this.parser = undefined;
    this.decoder = undefined;
    this.destroyRequest();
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
    let text: string = '';
    try {
      text = decoder.decodeToString(new Uint8Array(chunk), { stream: true });
    } catch (error) {
      this.failWithProtocol('Failed to decode the event stream');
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
    const listener: EventStreamListener | undefined = this.listener;
    this.release();
    if (listener === undefined) {
      return;
    }
    if (statusCode >= 400) {
      listener.onError(new OpenCodeError(
        kindForStatus(statusCode),
        `Event stream failed with HTTP ${statusCode}`,
        statusCode
      ));
      return;
    }
    listener.onClosed(statusCode);
  }

  private handleStreamFailure(error: BusinessError): void {
    if (!this.isActive) {
      return;
    }
    this.flushDecoder();
    if (!this.isActive) {
      return;
    }
    const listener: EventStreamListener | undefined = this.listener;
    this.release();
    if (listener === undefined) {
      return;
    }
    const code: number = error.code;
    const message: string = error.message !== undefined && error.message !== ''
      ? error.message
      : 'Event stream request failed';
    listener.onError(new OpenCodeError(kindForHttpCode(code), message));
  }

  private failWithProtocol(message: string): void {
    if (!this.isActive) {
      return;
    }
    const listener: EventStreamListener | undefined = this.listener;
    this.release();
    if (listener === undefined) {
      return;
    }
    listener.onError(new OpenCodeError(OpenCodeErrorKind.Protocol, message));
  }

  private release(): void {
    this.isActive = false;
    this.listener = undefined;
    this.parser = undefined;
    this.decoder = undefined;
    this.destroyRequest();
  }

  private destroyRequest(): void {
    const request: http.HttpRequest | undefined = this.request;
    this.request = undefined;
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

