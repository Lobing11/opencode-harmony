import { BridgeDevice } from '../models/Device';
import { BridgeError, BridgeErrorKind } from '../network/BridgeError';
import { PairingCertInfo, PairingGateway, PairingVerifyResult } from '../network/BridgeTypes';
import { DeviceCertStore, DeviceStore } from '../store/DeviceStore';
import { fingerprintOfCertPem } from '../utils/CertFingerprint';

export interface PairingQrPayload {
  host: string;
  port: number;
  code: string;
  fingerprint: string;
}

export interface PendingPairing {
  host: string;
  port: number;
  certPem: string;
  fingerprint: string;
}

export interface InspectOutcome {
  ok: boolean;
  pending: PendingPairing | undefined;
  errorCode: string;
  message: string;
  statusCode: number;
}

export interface PairingOutcome {
  ok: boolean;
  device: BridgeDevice | undefined;
  errorCode: string;
  message: string;
  statusCode: number;
  retryable: boolean;
  attemptsRemaining: number;
}

interface FlowError {
  errorCode: string;
  message: string;
  statusCode: number;
  retryable: boolean;
  attemptsRemaining: number;
}

export function isValidBridgeHost(raw: string): boolean {
  const host: string = raw.trim();
  if (host.length === 0 || host.length > 255) {
    return false;
  }
  if (host.indexOf('://') >= 0 || host.indexOf('/') >= 0 || host.indexOf(' ') >= 0 || host.indexOf('@') >= 0) {
    return false;
  }
  return /^[A-Za-z0-9.:\-\[\]]+$/.test(host);
}

export function parsePortValue(raw: string): number {
  const text: string = raw.trim();
  if (!/^[0-9]+$/.test(text)) {
    return -1;
  }
  const value: number = Number(text);
  if (!Number.isInteger(value) || value < 1 || value > 65535) {
    return -1;
  }
  return value;
}

export function parsePairingQrPayload(raw: string): PairingQrPayload | undefined {
  const text: string = raw.trim();
  const prefix: string = 'ochb://pair?';
  if (!text.startsWith(prefix)) {
    return undefined;
  }
  const query: string = text.substring(prefix.length);
  const parts: string[] = query.split('&');
  let host: string = '';
  let portText: string = '';
  let code: string = '';
  let fingerprint: string = '';
  let index: number = 0;
  while (index < parts.length) {
    const part: string = parts[index];
    const eq: number = part.indexOf('=');
    if (eq > 0) {
      const key: string = part.substring(0, eq);
      let value: string = part.substring(eq + 1);
      try {
        value = decodeURIComponent(value);
      } catch (error) {
        return undefined;
      }
      if (key === 'host') {
        host = value;
      } else if (key === 'port') {
        portText = value;
      } else if (key === 'code') {
        code = value;
      } else if (key === 'fp') {
        fingerprint = value.toLowerCase();
      }
    }
    index += 1;
  }
  if (!isValidBridgeHost(host)) {
    return undefined;
  }
  const port: number = parsePortValue(portText);
  if (port < 0) {
    return undefined;
  }
  if (!/^[0-9]{6}$/.test(code)) {
    return undefined;
  }
  if (!/^[0-9a-f]{64}$/.test(fingerprint)) {
    return undefined;
  }
  return { host: host, port: port, code: code, fingerprint: fingerprint };
}

function toFlowError(error: Object): FlowError {
  if (error instanceof BridgeError) {
    const bridgeError: BridgeError = error as BridgeError;
    let code: string = bridgeError.code;
    if (code.length === 0) {
      if (bridgeError.kind === BridgeErrorKind.Timeout) {
        code = 'timeout';
      } else if (bridgeError.kind === BridgeErrorKind.Tls) {
        code = 'tls_error';
      } else if (bridgeError.kind === BridgeErrorKind.Protocol) {
        code = 'protocol_error';
      } else {
        code = 'connection';
      }
    }
    return {
      errorCode: code,
      message: bridgeError.message,
      statusCode: bridgeError.statusCode,
      retryable: bridgeError.retryable,
      attemptsRemaining: bridgeError.attemptsRemaining
    };
  }
  return { errorCode: 'unknown', message: '配对失败，请稍后重试', statusCode: 0, retryable: false, attemptsRemaining: -1 };
}

/**
 * Pairing flow logic (pure, host-testable):
 *   inspect(): fetch cert over bootstrap TLS, compute SHA-256 of the DER locally,
 *              and require the Bridge-declared fingerprint to match.
 *   complete(): verify expected fingerprint (QR fp or user-confirmed manual fp),
 *              save cert to sandbox, call pairing/verify with caPath, persist
 *              the device token (via DeviceStore -> DeviceTokenStore) and the device.
 */
export class PairingFlow {
  private readonly gateway: PairingGateway;
  private readonly certStore: DeviceCertStore;
  private readonly deviceStore: DeviceStore;
  private readonly nowFn: () => number;

  constructor(gateway: PairingGateway, certStore: DeviceCertStore, deviceStore: DeviceStore,
    nowFn?: () => number) {
    this.gateway = gateway;
    this.certStore = certStore;
    this.deviceStore = deviceStore;
    this.nowFn = nowFn === undefined ? (): number => Date.now() : nowFn;
  }

  async inspect(hostRaw: string, port: number): Promise<InspectOutcome> {
    const host: string = hostRaw.trim();
    if (!isValidBridgeHost(host) || !Number.isInteger(port) || port < 1 || port > 65535) {
      return { ok: false, pending: undefined, errorCode: 'invalid_argument', message: '电脑地址或端口无效', statusCode: 0 };
    }
    try {
      const cert: PairingCertInfo = await this.gateway.fetchCertificate(host, port);
      const localFingerprint: string = fingerprintOfCertPem(cert.certPem);
      if (localFingerprint.length !== 64) {
        return { ok: false, pending: undefined, errorCode: 'protocol_error', message: '电脑返回的证书无效', statusCode: 0 };
      }
      if (cert.fingerprint.toLowerCase() !== localFingerprint) {
        return { ok: false, pending: undefined, errorCode: 'fingerprint_mismatch', message: '电脑返回的证书指纹不一致，已停止配对', statusCode: 0 };
      }
      const pending: PendingPairing = { host: host, port: port, certPem: cert.certPem, fingerprint: localFingerprint };
      return { ok: true, pending: pending, errorCode: '', message: '', statusCode: 0 };
    } catch (error) {
      const info: FlowError = toFlowError(error as Object);
      return { ok: false, pending: undefined, errorCode: info.errorCode, message: info.message, statusCode: info.statusCode };
    }
  }

  async complete(pending: PendingPairing, codeRaw: string, deviceNameRaw: string,
    expectedFingerprintRaw: string): Promise<PairingOutcome> {
    const code: string = codeRaw.trim();
    if (!/^[0-9]{6}$/.test(code)) {
      return {
        ok: false, device: undefined, errorCode: 'invalid_argument', message: '请输入 6 位数字配对码',
        statusCode: 0, retryable: false, attemptsRemaining: -1
      };
    }
    const expectedFingerprint: string = expectedFingerprintRaw.trim().toLowerCase();
    if (expectedFingerprint.length > 0 && expectedFingerprint !== pending.fingerprint) {
      return {
        ok: false, device: undefined, errorCode: 'fingerprint_mismatch', message: '电脑身份校验失败（证书指纹不一致），已停止配对',
        statusCode: 0, retryable: false, attemptsRemaining: -1
      };
    }
    const tempKey: string = 'pending_' + this.nowFn().toString();
    let savedTemp: boolean = false;
    try {
      const tempPath: string = await this.certStore.saveCert(tempKey, pending.certPem);
      savedTemp = true;
      const verified: PairingVerifyResult = await this.gateway.verifyPairing(pending.host, pending.port, tempPath, code, deviceNameRaw);
      if (verified.certFingerprint.length > 0 && verified.certFingerprint.toLowerCase() !== pending.fingerprint) {
        throw new BridgeError(BridgeErrorKind.Tls, '电脑身份校验失败（证书指纹不一致），已停止配对', 0, 'fingerprint_mismatch', false);
      }
      const nowMs: number = this.nowFn();
      const displayName: string = verified.bridgeName.trim().length > 0 ? verified.bridgeName.trim() : 'Bridge 电脑';
      const device: BridgeDevice = {
        id: verified.deviceId,
        name: displayName,
        host: pending.host,
        port: pending.port,
        certFingerprint: pending.fingerprint,
        createdAt: nowMs,
        lastConnectedAt: nowMs
      };
      await this.certStore.saveCert(verified.deviceId, pending.certPem);
      await this.deviceStore.add(device, verified.token);
      await this.certStore.removeCert(tempKey);
      savedTemp = false;
      return { ok: true, device: device, errorCode: '', message: '', statusCode: 0, retryable: false, attemptsRemaining: -1 };
    } catch (error) {
      if (savedTemp) {
        try {
          await this.certStore.removeCert(tempKey);
        } catch (cleanupError) {
          // ignore cleanup failure
        }
      }
      const info: FlowError = toFlowError(error as Object);
      return {
        ok: false, device: undefined, errorCode: info.errorCode, message: info.message, statusCode: info.statusCode,
        retryable: info.retryable, attemptsRemaining: info.attemptsRemaining
      };
    }
  }
}
