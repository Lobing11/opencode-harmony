export interface PairingCertInfo {
  certPem: string;
  fingerprint: string;
}

export interface PairingVerifyResult {
  deviceId: string;
  token: string;
  bridgeName: string;
  protocolVersion: string;
  certFingerprint: string;
  serverTime: string;
}

/** Pairing-related Bridge calls; implemented by BridgeClient, faked in host tests. */
export interface PairingGateway {
  fetchCertificate(host: string, port: number): Promise<PairingCertInfo>;
  verifyPairing(host: string, port: number, caPath: string, code: string, deviceName: string): Promise<PairingVerifyResult>;
  ping(host: string, port: number, caPath: string): Promise<boolean>;
}

export interface RemoteRoot {
  id: string;
  name: string;
  readOnly: boolean;
}

export interface RemoteEntry {
  name: string;
  type: string;
  size: number;
  modifiedAt: string;
}

export interface RemoteListResult {
  entries: RemoteEntry[];
  cursor: string;
}

export interface UploadCreateResult {
  transferId: string;
  chunkSize: number;
  maxChunkSize: number;
  remotePath: string;
  receivedBytes: number;
  totalBytes: number;
}

export interface TransferStateResult {
  transferId: string;
  direction: string;
  status: string;
  size: number;
  receivedBytes: number;
  sha256: string;
  remotePath: string;
  chunkSize?: number;
}

export interface TransferCompleteResult {
  transferId: string;
  status: string;
  remotePath: string;
  size: number;
  sha256: string;
  verified: boolean;
  completedAt: string;
}

export interface DownloadCreateResult {
  transferId: string;
  status: string;
  size: number;
  sha256: string;
  modifiedAt: string;
}

export interface ChunkResult {
  transferId: string;
  receivedBytes: number;
  nextOffset: number;
  totalBytes: number;
}
