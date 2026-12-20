import { describe, it, expect } from '@ohos/hypium';
import { OpenCodeErrorKind } from '../main/ets/network/OpenCodeError';
import {
  DEFAULT_RECONNECT_CONFIG,
  isReconnectable,
  isRetryableStatus,
  ReconnectBackoff,
  ReconnectConfig,
  ReconnectDecision
} from '../main/ets/network/ReconnectBackoff';

export default function reconnectBackoffTest() {
  describe('reconnectBackoff', () => {
    it('doubles from 1s and caps at 30s by default', 0, () => {
      expect(DEFAULT_RECONNECT_CONFIG.initialDelayMs).assertEqual(1000);
      expect(DEFAULT_RECONNECT_CONFIG.multiplier).assertEqual(2);
      expect(DEFAULT_RECONNECT_CONFIG.maxDelayMs).assertEqual(30000);

      const backoff: ReconnectBackoff = new ReconnectBackoff();
      const expectedAttempts: number[] = [1, 2, 3, 4, 5, 6, 7];
      const expectedDelays: number[] = [1000, 2000, 4000, 8000, 16000, 30000, 30000];
      for (let index = 0; index < expectedDelays.length; index++) {
        const decision: ReconnectDecision = backoff.next();
        expect(decision.attempt).assertEqual(expectedAttempts[index]);
        expect(decision.delayMs).assertEqual(expectedDelays[index]);
      }
      expect(backoff.getAttemptCount()).assertEqual(7);
    });

    it('supports a custom backoff configuration', 0, () => {
      const config: ReconnectConfig = { initialDelayMs: 500, multiplier: 3, maxDelayMs: 5000 };
      const backoff: ReconnectBackoff = new ReconnectBackoff(config);
      expect(backoff.next().delayMs).assertEqual(500);
      expect(backoff.next().delayMs).assertEqual(1500);
      expect(backoff.next().delayMs).assertEqual(4500);
      expect(backoff.next().delayMs).assertEqual(5000);
      expect(backoff.next().delayMs).assertEqual(5000);
    });

    it('resets the attempt counter after a successful connection', 0, () => {
      const backoff: ReconnectBackoff = new ReconnectBackoff();
      backoff.next();
      backoff.next();
      expect(backoff.getAttemptCount()).assertEqual(2);
      backoff.reset();
      expect(backoff.getAttemptCount()).assertEqual(0);
      const decision: ReconnectDecision = backoff.next();
      expect(decision.attempt).assertEqual(1);
      expect(decision.delayMs).assertEqual(1000);
    });

    it('retries transient HTTP statuses only', 0, () => {
      expect(isRetryableStatus(0)).assertTrue();
      expect(isRetryableStatus(200)).assertTrue();
      expect(isRetryableStatus(400)).assertFalse();
      expect(isRetryableStatus(401)).assertFalse();
      expect(isRetryableStatus(403)).assertFalse();
      expect(isRetryableStatus(404)).assertFalse();
      expect(isRetryableStatus(408)).assertTrue();
      expect(isRetryableStatus(429)).assertTrue();
      expect(isRetryableStatus(500)).assertTrue();
      expect(isRetryableStatus(502)).assertTrue();
      expect(isRetryableStatus(503)).assertTrue();
    });

    it('does not reconnect on permanent failures', 0, () => {
      expect(isReconnectable(OpenCodeErrorKind.Unauthorized, 401)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.InvalidRequest, 400)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.NotFound, 404)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Server, 403)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Config, 0)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Unauthorized, 0)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Forbidden, 0)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Conflict, 0)).assertFalse();
    });

    it('reconnects on network and transient failures', 0, () => {
      expect(isReconnectable(OpenCodeErrorKind.Connection, 0)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Timeout, 0)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Protocol, 0)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Unknown, 0)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Server, 500)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Server, 503)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Server, 429)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.RateLimited, 429)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.ServerUnavailable, 503)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.ServerUnavailable, 502)).assertTrue();
      expect(isReconnectable(OpenCodeErrorKind.Forbidden, 403)).assertFalse();
      expect(isReconnectable(OpenCodeErrorKind.Conflict, 409)).assertFalse();
    });
  });
}
