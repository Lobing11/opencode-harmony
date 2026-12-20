export enum BridgeErrorKind {
  Timeout = 'timeout',
  Connection = 'connection',
  Tls = 'tls',
  Protocol = 'protocol',
  Http = 'http',
  Config = 'config',
  Unknown = 'unknown'
}

interface RawErrorEnvelope {
  error?: RawErrorDetail;
}

interface RawExistingInfo {
  name?: string;
  size?: number;
  modifiedAt?: string;
}

interface RawErrorDetails {
  attemptsRemaining?: number;
  expectedOffset?: number;
  existing?: RawExistingInfo;
}

interface RawErrorDetail {
  code?: string;
  message?: string;
  retryable?: boolean;
  details?: RawErrorDetails;
}

export class BridgeError extends Error {
  readonly kind: BridgeErrorKind;
  readonly statusCode: number;
  readonly code: string;
  readonly retryable: boolean;
  readonly attemptsRemaining: number;
  expectedOffset: number = -1;
  existingSize: number = -1;
  existingModifiedAt: string = '';

  constructor(kind: BridgeErrorKind, message: string, statusCode: number = 0, code: string = '', retryable: boolean = false,
    attemptsRemaining: number = -1) {
    super(message);
    this.name = 'BridgeError';
    this.kind = kind;
    this.statusCode = statusCode;
    this.code = code;
    this.retryable = retryable;
    this.attemptsRemaining = attemptsRemaining;
  }
}

export function kindForBridgeStatus(status: number): BridgeErrorKind {
  if (status === 401) {
    return BridgeErrorKind.Config;
  }
  if (status >= 400 && status < 500) {
    return BridgeErrorKind.Http;
  }
  if (status >= 500) {
    return BridgeErrorKind.Connection;
  }
  return BridgeErrorKind.Unknown;
}

/** Parses the Bridge error envelope {error:{code,message,retryable}} or falls back by status. */
export function bridgeErrorFromResponse(status: number, body: string): BridgeError {
  let code: string = '';
  let message: string = '';
  let retryable: boolean = false;
  let attemptsRemaining: number = -1;
  let expectedOffset: number = -1;
  let existingSize: number = -1;
  let existingModifiedAt: string = '';
  try {
    const parsed: RawErrorEnvelope = JSON.parse(body) as RawErrorEnvelope;
    const detail: RawErrorDetail | undefined = parsed.error;
    if (detail !== undefined && detail !== null) {
      code = typeof detail.code === 'string' ? detail.code : '';
      message = typeof detail.message === 'string' ? detail.message : '';
      retryable = detail.retryable === true;
      const extra: RawErrorDetails | undefined = detail.details;
      if (extra !== undefined && extra !== null) {
        if (typeof extra.attemptsRemaining === 'number') {
          attemptsRemaining = extra.attemptsRemaining;
        }
        if (typeof extra.expectedOffset === 'number') {
          expectedOffset = extra.expectedOffset;
        }
        const existing: RawExistingInfo | undefined = extra.existing;
        if (existing !== undefined && existing !== null) {
          if (typeof existing.size === 'number') {
            existingSize = existing.size;
          }
          if (typeof existing.modifiedAt === 'string') {
            existingModifiedAt = existing.modifiedAt;
          }
        }
      }
    }
  } catch (error) {
    code = '';
  }
  if (code.length === 0) {
    if (status === 400) {
      code = 'bad_request';
    } else if (status === 401) {
      code = 'invalid_token';
    } else if (status === 403) {
      code = 'forbidden';
    } else if (status === 404) {
      code = 'not_found';
    } else if (status === 409) {
      code = 'conflict';
    } else if (status === 413) {
      code = 'chunk_too_large';
    } else if (status === 416) {
      code = 'range_not_satisfiable';
    } else if (status === 422) {
      code = 'checksum_mismatch';
    } else if (status === 429) {
      code = 'rate_limited';
    } else {
      code = 'http_' + status;
    }
  }
  if (message.length === 0) {
    message = 'Bridge responded with HTTP ' + status;
  }
  const bridgeError: BridgeError = new BridgeError(kindForBridgeStatus(status), message, status, code, retryable, attemptsRemaining);
  bridgeError.expectedOffset = expectedOffset;
  bridgeError.existingSize = existingSize;
  bridgeError.existingModifiedAt = existingModifiedAt;
  return bridgeError;
}

export function bridgeProtocolError(message: string, statusCode: number = 0): BridgeError {
  return new BridgeError(BridgeErrorKind.Protocol, message, statusCode, 'protocol_error', false);
}
