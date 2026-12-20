export interface SpeedSample {
  timeMs: number;
  bytes: number;
}

/** Sliding ~3 second window average speed; returns 0 when samples are insufficient. */
export class SpeedTracker {
  private samples: SpeedSample[] = [];
  private windowMs: number;

  constructor(windowMs: number = 3000) {
    this.windowMs = windowMs;
  }

  reset(bytes: number, nowMs: number): void {
    this.samples = [];
    this.add(bytes, nowMs);
  }

  add(bytes: number, nowMs: number): void {
    this.samples.push({ timeMs: nowMs, bytes: bytes });
    const cutoff: number = nowMs - this.windowMs;
    while (this.samples.length > 2 && this.samples[0].timeMs < cutoff) {
      this.samples.shift();
    }
  }

  speedBytesPerSec(nowMs: number): number {
    if (this.samples.length < 2) {
      return 0;
    }
    const first: SpeedSample = this.samples[0];
    const last: SpeedSample = this.samples[this.samples.length - 1];
    const elapsedMs: number = last.timeMs - first.timeMs;
    if (elapsedMs < 500) {
      return 0;
    }
    const delta: number = last.bytes - first.bytes;
    if (delta <= 0) {
      return 0;
    }
    return Math.round((delta * 1000) / elapsedMs);
  }
}

/** Remaining seconds rounded up; -1 when unknown (no speed / already done). */
export function computeEtaSeconds(remainingBytes: number, speedBytesPerSec: number): number {
  if (speedBytesPerSec <= 0 || remainingBytes <= 0) {
    return -1;
  }
  return Math.ceil(remainingBytes / speedBytesPerSec);
}
