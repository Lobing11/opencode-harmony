/**
 * One Server-Sent Events frame (terminated by a blank line).
 * Only the fields this client uses are exposed; comments and `retry` are
 * accepted by the parser but not surfaced.
 */
export interface SseFrame {
  event: string;
  data: string;
  id: string;
}

/**
 * Incremental, transport-free SSE parser.
 *
 * @ohos.net.http delivers chunks that do not line up with SSE frame boundaries,
 * and the stream may split anywhere (including between `\r` and `\n` or inside
 * a multi-byte UTF-8 sequence after decoding). This parser keeps its own buffer
 * and returns only complete frames for each chunk; `finish()` flushes at EOF.
 *
 * Follows the SSE line rules that matter here:
 *   - lines end with `\n`, `\r\n` or lone `\r`
 *   - blank line dispatches the pending event
 *   - lines starting with `:` are comments (e.g. `: heartbeat`)
 *   - `data:` lines join with `\n`; one leading space after `:` is stripped
 *   - `event:` / `id:` are recognised; no `data` line means no frame
 */
export class SseParser {
  private buffer: string = '';
  private eventName: string = '';
  private dataLines: string[] = [];
  private lastId: string = '';
  private hasData: boolean = false;

  /** Feeds decoded text and returns the frames completed by this chunk. */
  append(chunk: string): SseFrame[] {
    const frames: SseFrame[] = [];
    if (chunk.length > 0) {
      this.buffer += chunk;
    }
    this.drain(false, frames);
    return frames;
  }

  /** Flushes buffered text at end of stream (decoder must be flushed first). */
  finish(): SseFrame[] {
    const frames: SseFrame[] = [];
    this.drain(true, frames);
    if (this.hasData) {
      this.dispatch(frames);
    }
    return frames;
  }

  /** Drops all buffered state (used on stop/reconnect). */
  reset(): void {
    this.buffer = '';
    this.eventName = '';
    this.dataLines = [];
    this.lastId = '';
    this.hasData = false;
  }

  private drain(atEnd: boolean, frames: SseFrame[]): void {
    while (true) {
      const line: string | undefined = this.nextLine(atEnd);
      if (line === undefined) {
        return;
      }
      this.processLine(line, frames);
    }
  }

  private nextLine(atEnd: boolean): string | undefined {
    for (let index = 0; index < this.buffer.length; index++) {
      const ch: string = this.buffer.charAt(index);
      if (ch === '\n') {
        const line: string = this.buffer.substring(0, index);
        this.buffer = this.buffer.substring(index + 1);
        return line;
      }
      if (ch === '\r') {
        // A trailing \r may be the first half of \r\n in the next chunk.
        if (index === this.buffer.length - 1 && !atEnd) {
          return undefined;
        }
        let skip: number = index + 1;
        if (index + 1 < this.buffer.length && this.buffer.charAt(index + 1) === '\n') {
          skip = index + 2;
        }
        const line: string = this.buffer.substring(0, index);
        this.buffer = this.buffer.substring(skip);
        return line;
      }
    }
    if (atEnd && this.buffer.length > 0) {
      const line: string = this.buffer;
      this.buffer = '';
      return line;
    }
    return undefined;
  }

  private processLine(line: string, frames: SseFrame[]): void {
    if (line.length === 0) {
      if (this.hasData) {
        this.dispatch(frames);
      }
      return;
    }
    if (line.startsWith(':')) {
      return;
    }
    const colon: number = line.indexOf(':');
    let field: string = line;
    let value: string = '';
    if (colon >= 0) {
      field = line.substring(0, colon);
      value = line.substring(colon + 1);
      if (value.startsWith(' ')) {
        value = value.substring(1);
      }
    }
    if (field === 'data') {
      this.dataLines.push(value);
      this.hasData = true;
    } else if (field === 'event') {
      this.eventName = value;
    } else if (field === 'id') {
      if (value.indexOf('\0') < 0) {
        this.lastId = value;
      }
    }
  }

  private dispatch(frames: SseFrame[]): void {
    const frame: SseFrame = {
      event: this.eventName.length > 0 ? this.eventName : 'message',
      data: this.dataLines.join('\n'),
      id: this.lastId
    };
    frames.push(frame);
    this.eventName = '';
    this.dataLines = [];
    this.hasData = false;
  }
}
