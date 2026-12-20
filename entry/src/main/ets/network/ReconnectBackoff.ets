import { OpenCodeErrorKind } from './OpenCodeError';

export interface ReconnectConfig {
  initialDelayMs: number;
  multiplier: number;
  maxDelayMs: number;
}

/** Default SSE reconnect backoff: 1s, 2s, 4s, 8s, 16s, 30s, 30s, ... */
export const DEFAULT_RECONNECT_CONFIG: ReconnectConfig = {
  initialDelayMs: 1000,
  multiplier: 2,
  maxDelayMs: 30000
};

export interface ReconnectDecision {
  /** 1-based reconnect attempt number. */
  attempt: number;
  delayMs: number;
}

/**
 * Deterministic exponential backoff for SSE reconnects.
 * Kept free of platform modules so the schedule is covered by host unit tests.
 */
export class ReconnectBackoff {
  private readonly config: ReconnectConfig;
  private attemptCount: number = 0;

  constructor(config: ReconnectConfig = DEFAULT_RECONNECT_CONFIG) {
    this.config = config;
  }

  /** Returns the next attempt number and capped delay, then advances the attempt counter. */
  next(): ReconnectDecision {
    const exponent: number = this.attemptCount;
    this.attemptCount += 1;
    const rawDelay: number = this.config.initialDelayMs * Math.pow(this.config.multiplier, exponent);
    const delayMs: number = Math.min(this.config.maxDelayMs, Math.round(rawDelay));
    return { attempt: this.attemptCount, delayMs: delayMs };
  }

  /** Resets the attempt counter after a connection succeeds. */
  reset(): void {
    this.attemptCount = 0;
  }

  getAttemptCount(): number {
    return this.attemptCount;
  }
}

/** HTTP statuses worth retrying: 408, 429 and 5xx; other 4xx are permanent. */
export function isRetryableStatus(statusCode: number): boolean {
  if (statusCode <= 0) {
    return true;
  }
  if (statusCode < 400) {
    return true;
  }
  if (statusCode === 408 || statusCode === 429) {
    return true;
  }
  return statusCode >= 500;
}

/**
 * Whether a stream failure should trigger an automatic reconnect.
 *   - HTTP status errors use the status code (400/401/403/404 are permanent)
 *   - transport errors have status 0; Connection/Timeout/Protocol/Unknown retry,
 *     Config (cleartext blocked / bad URL / permission missing) does not.
 */
export function isReconnectable(kind: OpenCodeErrorKind, statusCode: number): boolean {
  if (statusCode > 0) {
    return isRetryableStatus(statusCode);
  }
  if (kind === OpenCodeErrorKind.Unauthorized || kind === OpenCodeErrorKind.InvalidRequest ||
    kind === OpenCodeErrorKind.NotFound || kind === OpenCodeErrorKind.Config ||
    kind === OpenCodeErrorKind.Forbidden || kind === OpenCodeErrorKind.Conflict) {
    return false;
  }
  return true;
}
