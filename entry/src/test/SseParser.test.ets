import { describe, it, expect } from '@ohos/hypium';
import { SseFrame, SseParser } from '../main/ets/network/SseParser';

function feedChunks(chunks: string[]): SseFrame[] {
  const parser: SseParser = new SseParser();
  const frames: SseFrame[] = [];
  for (let index = 0; index < chunks.length; index++) {
    const part: SseFrame[] = parser.append(chunks[index]);
    for (let partIndex = 0; partIndex < part.length; partIndex++) {
      frames.push(part[partIndex]);
    }
  }
  const rest: SseFrame[] = parser.finish();
  for (let restIndex = 0; restIndex < rest.length; restIndex++) {
    frames.push(rest[restIndex]);
  }
  return frames;
}

export default function sseParserTest() {
  describe('sseParser', () => {
    it('parses one frame split at every character boundary', 0, () => {
      const text: string = 'data: {"type":"session.text.delta","data":{"delta":"hi"}}\n\n';
      for (let split = 0; split <= text.length; split++) {
        const frames: SseFrame[] = feedChunks([text.substring(0, split), text.substring(split)]);
        expect(frames.length).assertEqual(1);
        expect(frames[0].data).assertEqual('{"type":"session.text.delta","data":{"delta":"hi"}}');
      }
    });

    it('parses multiple frames from one chunk', 0, () => {
      const frames: SseFrame[] = feedChunks([
        'data: one\n\ndata: two\n\ndata: three\n\n'
      ]);
      expect(frames.length).assertEqual(3);
      expect(frames[0].data).assertEqual('one');
      expect(frames[1].data).assertEqual('two');
      expect(frames[2].data).assertEqual('three');
    });

    it('ignores comments and heartbeat blank lines', 0, () => {
      const frames: SseFrame[] = feedChunks([
        ': heartbeat\n\n\n: another\n\ndata: {"ok":true}\n\n: heartbeat\n\n'
      ]);
      expect(frames.length).assertEqual(1);
      expect(frames[0].data).assertEqual('{"ok":true}');
    });

    it('joins multi-line data fields with a newline', 0, () => {
      const frames: SseFrame[] = feedChunks(['data: line1\ndata: line2\ndata:line3\n\n']);
      expect(frames.length).assertEqual(1);
      expect(frames[0].data).assertEqual('line1\nline2\nline3');
    });

    it('handles CRLF even when split between CR and LF', 0, () => {
      const frames: SseFrame[] = feedChunks(['data: a\r', '\n\r', '\ndata: b\r\n\r\n']);
      expect(frames.length).assertEqual(2);
      expect(frames[0].data).assertEqual('a');
      expect(frames[1].data).assertEqual('b');
    });

    it('supports lone CR line endings', 0, () => {
      const frames: SseFrame[] = feedChunks(['data: one\r\rdata: two\r\r']);
      expect(frames.length).assertEqual(2);
      expect(frames[0].data).assertEqual('one');
      expect(frames[1].data).assertEqual('two');
    });

    it('recognises event and id fields and defaults event to message', 0, () => {
      const frames: SseFrame[] = feedChunks([
        'event: custom\nid: 42\ndata: payload\n\ndata: plain\n\n'
      ]);
      expect(frames.length).assertEqual(2);
      expect(frames[0].event).assertEqual('custom');
      expect(frames[0].id).assertEqual('42');
      expect(frames[0].data).assertEqual('payload');
      expect(frames[1].event).assertEqual('message');
      expect(frames[1].id).assertEqual('42');
    });

    it('skips blocks without data and flushes a pending frame on finish', 0, () => {
      const frames: SseFrame[] = feedChunks(['event: no-data\n\ndata: tail']);
      expect(frames.length).assertEqual(1);
      expect(frames[0].data).assertEqual('tail');
    });

    it('keeps multi-byte text intact when chunks split around it', 0, () => {
      const frames: SseFrame[] = feedChunks(['data: {"text":"你', '好，世界"}', '\n\n']);
      expect(frames.length).assertEqual(1);
      expect(frames[0].data).assertEqual('{"text":"你好，世界"}');
    });

    it('resets buffered state', 0, () => {
      const parser: SseParser = new SseParser();
      expect(parser.append('data: partial').length).assertEqual(0);
      parser.reset();
      const frames: SseFrame[] = parser.finish();
      expect(frames.length).assertEqual(0);
    });
  });
}
