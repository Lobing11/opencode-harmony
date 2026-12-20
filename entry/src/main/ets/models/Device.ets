export interface BridgeDevice {
  id: string;
  name: string;
  host: string;
  port: number;
  certFingerprint: string;
  createdAt: number;
  lastConnectedAt: number;
}

export interface StoredDeviceState {
  devices: BridgeDevice[];
  currentDeviceId: string;
}

export const DEFAULT_DEVICE_NAME: string = 'Bridge 电脑';
export const MAX_DEVICE_NAME_LENGTH: number = 32;

export function displayDeviceName(name: string): string {
  const trimmed: string = name.trim();
  return trimmed.length > 0 ? trimmed : DEFAULT_DEVICE_NAME;
}

/** Returns '' when valid, otherwise a reason code (too_short / too_long). */
export function deviceNameIssue(raw: string): string {
  const trimmed: string = raw.trim();
  if (trimmed.length === 0) {
    return 'too_short';
  }
  if (trimmed.length > MAX_DEVICE_NAME_LENGTH) {
    return 'too_long';
  }
  return '';
}
