import { createHash, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const PAIRING_TTL_MS = 300000;
export const MAX_PAIRING_ATTEMPTS = 5;
export const MAX_DEVICES = 16;

export interface PairingErrorPayload {
  status: number;
  code: string;
  message: string;
  retryable: boolean;
  details?: Record<string, unknown>;
}

export interface StartPairingInput {
  host: string;
  port: number;
  certFingerprint: string;
}

export interface PairingStartResult {
  code: string;
  ttlSeconds: number;
  expiresAt: string;
  host: string;
  port: number;
  certFingerprint: string;
  qrPayload: string;
}

export interface DeviceRecord {
  deviceId: string;
  name: string;
  tokenHash: string;
  createdAt: string;
  lastSeenAt: string | null;
}

export interface VerifySuccessPayload {
  deviceId: string;
  token: string;
  bridgeName: string;
  protocolVersion: string;
  serverTime: string;
  certFingerprint: string;
}

export interface VerifyMeta {
  bridgeName: string;
  protocolVersion: string;
  certFingerprint: string;
}

export type VerifyOutcome = { ok: true; data: VerifySuccessPayload } | { ok: false; error: PairingErrorPayload };
export type AuthOutcome = { ok: true; device: DeviceRecord } | { ok: false; code: 'missing_token' | 'invalid_token'; message: string };

export interface PairingServiceOptions {
  statePath?: string;
  now?: () => number;
  ttlMs?: number;
  maxAttempts?: number;
  maxDevices?: number;
}

interface PairingSession {
  code: string;
  expiresAtMs: number;
  attemptsRemaining: number;
}

interface PersistedState {
  devices: DeviceRecord[];
}

function sha256Hex(text: string): string {
  return createHash('sha256').update(text, 'utf8').digest('hex');
}

function safeEqual(a: string, b: string): boolean {
  const left = Buffer.from(sha256Hex(a), 'hex');
  const right = Buffer.from(sha256Hex(b), 'hex');
  return left.length === right.length && timingSafeEqual(left, right);
}

function normalizeDeviceName(raw: unknown): string | null {
  if (raw === undefined || raw === null || raw === '') {
    return 'Unknown device';
  }
  if (typeof raw !== 'string') {
    return null;
  }
  const trimmed = raw.trim();
  if (trimmed.length === 0 || trimmed.length > 64) {
    return null;
  }
  return trimmed;
}

function makeError(status: number, code: string, message: string, retryable: boolean,
  details?: Record<string, unknown>): VerifyOutcome {
  const error: PairingErrorPayload = { status: status, code: code, message: message, retryable: retryable };
  if (details !== undefined) {
    error.details = details;
  }
  return { ok: false, error: error };
}

export function buildQrPayload(host: string, port: number, code: string, fingerprint: string): string {
  return 'ochb://pair?v=1&host=' + encodeURIComponent(host) + '&port=' + port + '&code=' + code + '&fp=' + fingerprint;
}

/**
 * V1.1-08 Bridge pairing and device-token service:
 * - 6-digit one-time code, 300 s TTL, at most 5 wrong attempts per code
 * - new start invalidates the previous active code
 * - tokens are 32 random bytes (base64url); only SHA-256(token) is stored
 * - device records persist as JSON (never plaintext tokens)
 */
export class PairingService {
  private readonly statePath: string | undefined;
  private readonly nowFn: () => number;
  private readonly ttlMs: number;
  private readonly maxAttempts: number;
  private readonly maxDevices: number;
  private devices: DeviceRecord[] = [];
  private active: PairingSession | null = null;
  private usedCode: string | null = null;

  constructor(options: PairingServiceOptions = {}) {
    this.statePath = options.statePath;
    this.nowFn = options.now ?? (() => Date.now());
    this.ttlMs = options.ttlMs ?? PAIRING_TTL_MS;
    this.maxAttempts = options.maxAttempts ?? MAX_PAIRING_ATTEMPTS;
    this.maxDevices = options.maxDevices ?? MAX_DEVICES;
    this.load();
  }

  private load(): void {
    if (!this.statePath || !fs.existsSync(this.statePath)) {
      return;
    }
    try {
      const parsed = JSON.parse(fs.readFileSync(this.statePath, 'utf8')) as PersistedState;
      const list = Array.isArray(parsed.devices) ? parsed.devices : [];
      const loaded: DeviceRecord[] = [];
      for (const item of list) {
        if (item && typeof item.deviceId === 'string' && typeof item.name === 'string' && typeof item.tokenHash === 'string'
          && typeof item.createdAt === 'string') {
          loaded.push({
            deviceId: item.deviceId,
            name: item.name,
            tokenHash: item.tokenHash,
            createdAt: item.createdAt,
            lastSeenAt: typeof item.lastSeenAt === 'string' ? item.lastSeenAt : null
          });
        }
      }
      this.devices = loaded;
    } catch (error) {
      this.devices = [];
    }
  }

  private save(): void {
    if (!this.statePath) {
      return;
    }
    const dir = path.dirname(this.statePath);
    fs.mkdirSync(dir, { recursive: true });
    const state: PersistedState = { devices: this.devices };
    const tmpPath = this.statePath + '.tmp';
    fs.writeFileSync(tmpPath, JSON.stringify(state, null, 2), { encoding: 'utf8', mode: 0o600 });
    fs.renameSync(tmpPath, this.statePath);
  }

  startPairing(input: StartPairingInput): PairingStartResult {
    const code = String(randomInt(0, 1000000)).padStart(6, '0');
    const nowMs = this.nowFn();
    this.active = { code: code, expiresAtMs: nowMs + this.ttlMs, attemptsRemaining: this.maxAttempts };
    this.usedCode = null;
    const fingerprint = input.certFingerprint.toLowerCase();
    return {
      code: code,
      ttlSeconds: Math.floor(this.ttlMs / 1000),
      expiresAt: new Date(nowMs + this.ttlMs).toISOString(),
      host: input.host,
      port: input.port,
      certFingerprint: fingerprint,
      qrPayload: buildQrPayload(input.host, input.port, code, fingerprint)
    };
  }

  verify(codeRaw: unknown, deviceNameRaw: unknown, meta: VerifyMeta): VerifyOutcome {
    if (typeof codeRaw !== 'string' || !/^\d{6}$/.test(codeRaw.trim())) {
      return makeError(400, 'invalid_argument', 'code must be a 6-digit string', false);
    }
    const code = codeRaw.trim();
    const deviceName = normalizeDeviceName(deviceNameRaw);
    if (deviceName === null) {
      return makeError(400, 'invalid_argument', 'deviceName must be 1-64 characters', false);
    }
    const session = this.active;
    if (session === null) {
      if (this.usedCode !== null && safeEqual(code, this.usedCode)) {
        return makeError(400, 'pairing_code_used', 'Pairing code was already used', false);
      }
      return makeError(400, 'pairing_not_active', 'No active pairing session', false);
    }
    if (this.nowFn() > session.expiresAtMs) {
      return makeError(400, 'pairing_code_expired', 'Pairing code has expired', false);
    }
    if (!safeEqual(code, session.code)) {
      session.attemptsRemaining -= 1;
      if (session.attemptsRemaining <= 0) {
        this.active = null;
        return makeError(429, 'pairing_too_many_attempts', 'Too many invalid pairing attempts; start pairing again', false);
      }
      return makeError(400, 'pairing_code_invalid', 'Pairing code is incorrect', false,
        { attemptsRemaining: session.attemptsRemaining });
    }
    if (this.devices.length >= this.maxDevices) {
      return makeError(409, 'device_limit_reached', 'Maximum number of paired devices reached', false);
    }
    const deviceId = 'dev_' + randomBytes(8).toString('hex');
    const token = randomBytes(32).toString('base64url');
    const nowIso = new Date(this.nowFn()).toISOString();
    const record: DeviceRecord = {
      deviceId: deviceId,
      name: deviceName,
      tokenHash: sha256Hex(token),
      createdAt: nowIso,
      lastSeenAt: null
    };
    this.devices.push(record);
    this.active = null;
    this.usedCode = code;
    this.save();
    return {
      ok: true,
      data: {
        deviceId: deviceId,
        token: token,
        bridgeName: meta.bridgeName,
        protocolVersion: meta.protocolVersion,
        serverTime: nowIso,
        certFingerprint: meta.certFingerprint.toLowerCase()
      }
    };
  }

  authenticate(token: string | undefined): AuthOutcome {
    if (token === undefined || token.trim().length === 0) {
      return { ok: false, code: 'missing_token', message: 'Authorization: Bearer token is required' };
    }
    const hashBuf = Buffer.from(sha256Hex(token.trim()), 'hex');
    for (const device of this.devices) {
      const stored = Buffer.from(device.tokenHash, 'hex');
      if (stored.length === hashBuf.length && timingSafeEqual(stored, hashBuf)) {
        device.lastSeenAt = new Date(this.nowFn()).toISOString();
        return { ok: true, device: device };
      }
    }
    return { ok: false, code: 'invalid_token', message: 'Device token is invalid or was removed' };
  }

  listDevices(): DeviceRecord[] {
    return this.devices.slice();
  }
}
