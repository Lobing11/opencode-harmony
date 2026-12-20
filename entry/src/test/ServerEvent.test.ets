import { describe, it, expect } from '@ohos/hypium';
import {
  EVENT_SESSION_EXECUTION_FAILED,
  EVENT_SESSION_TEXT_DELTA,
  eventErrorMessage,
  eventSessionID,
  parseServerEvent,
  ServerEvent
} from '../main/ets/models/ServerEvent';

export default function serverEventTest() {
  describe('serverEvent', () => {
    it('parses a text delta event', 0, () => {
      const raw: string = '{"id":"evt_1","created":10,"type":"session.text.delta",' +
        '"data":{"sessionID":"ses_1","assistantMessageID":"msg_1","ordinal":0,"delta":"你好"}}';
      const event: ServerEvent | undefined = parseServerEvent(raw);
      expect(event !== undefined).assertTrue();
      if (event !== undefined) {
        expect(event.type).assertEqual(EVENT_SESSION_TEXT_DELTA);
        expect(eventSessionID(event)).assertEqual('ses_1');
        expect(event.data !== undefined && event.data.delta === '你好').assertTrue();
      }
    });

    it('rejects empty, malformed and typeless payloads', 0, () => {
      expect(parseServerEvent('') === undefined).assertTrue();
      expect(parseServerEvent('not json') === undefined).assertTrue();
      expect(parseServerEvent('{}') === undefined).assertTrue();
      expect(parseServerEvent('{"type":123}') === undefined).assertTrue();
      expect(parseServerEvent('null') === undefined).assertTrue();
    });

    it('extracts session id and structured error message', 0, () => {
      const raw: string = '{"id":"evt_2","type":"session.execution.failed",' +
        '"data":{"sessionID":"ses_9","error":{"type":"provider","message":"no model available"}}}';
      const event: ServerEvent | undefined = parseServerEvent(raw);
      expect(event !== undefined).assertTrue();
      if (event !== undefined) {
        expect(event.type).assertEqual(EVENT_SESSION_EXECUTION_FAILED);
        expect(eventSessionID(event)).assertEqual('ses_9');
        expect(eventErrorMessage(event)).assertEqual('no model available');
      }
    });

    it('returns empty helpers for events without data', 0, () => {
      const event: ServerEvent | undefined = parseServerEvent('{"id":"evt_3","type":"server.connected"}');
      expect(event !== undefined).assertTrue();
      if (event !== undefined) {
        expect(eventSessionID(event)).assertEqual('');
        expect(eventErrorMessage(event)).assertEqual('');
      }
    });
  });
}
