import { BridgeError, BridgeErrorKind } from '../network/BridgeError';
import {
  CATEGORY_CHECKSUM,
  CATEGORY_FORBIDDEN,
  CATEGORY_NETWORK,
  CATEGORY_NOT_FOUND,
  CATEGORY_PROTOCOL,
  CATEGORY_SERVER,
  CATEGORY_STORAGE,
  CATEGORY_TIMEOUT,
  CATEGORY_UNAUTHORIZED
} from '../models/Transfer';

/** Internal failure carrying a PRD §6.7 category (used by file I/O and engine guards). */
export class TransferFailure extends Error {
  readonly category: string;

  constructor(category: string, message: string) {
    super(message);
    this.name = 'TransferFailure';
    this.category = category;
  }
}

export interface ErrorClassification {
  category: string;
  autoRetry: boolean;
}

function categoryForCode(code: string): string {
  if (code === 'invalid_token' || code === 'missing_token') {
    return CATEGORY_UNAUTHORIZED;
  }
  if (code === 'permission_denied' || code === 'root_not_allowed' || code === 'path_outside_root' || code === 'forbidden') {
    return CATEGORY_FORBIDDEN;
  }
  if (code === 'path_not_found' || code === 'file_not_found' || code === 'not_found') {
    return CATEGORY_NOT_FOUND;
  }
  if (code === 'transfer_not_found' || code === 'transfer_state' || code === 'internal_error'
    || code === 'service_unavailable') {
    return CATEGORY_SERVER;
  }
  if (code === 'checksum_mismatch') {
    return CATEGORY_CHECKSUM;
  }
  if (code === 'insufficient_storage') {
    return CATEGORY_STORAGE;
  }
  if (code === 'transfer_limit_reached' || code === 'incomplete') {
    return CATEGORY_NETWORK;
  }
  return '';
}

function categoryForStatus(status: number): string {
  if (status === 401) {
    return CATEGORY_UNAUTHORIZED;
  }
  if (status === 403) {
    return CATEGORY_FORBIDDEN;
  }
  if (status === 404) {
    return CATEGORY_NOT_FOUND;
  }
  if (status === 507) {
    return CATEGORY_STORAGE;
  }
  if (status === 422) {
    return CATEGORY_CHECKSUM;
  }
  if (status === 503) {
    return CATEGORY_SERVER;
  }
  return '';
}

/** Maps any thrown value to a PRD §6.7 error category and auto-retry flag. */
export function classifyTransferError(error: Object): ErrorClassification {
  if (error instanceof TransferFailure) {
    const failure: TransferFailure = error as TransferFailure;
    const retry: boolean = failure.category === CATEGORY_NETWORK || failure.category === CATEGORY_TIMEOUT;
    return { category: failure.category, autoRetry: retry };
  }
  if (error instanceof BridgeError) {
    const bridge: BridgeError = error as BridgeError;
    let category: string = categoryForCode(bridge.code);
    if (category.length === 0) {
      category = categoryForStatus(bridge.statusCode);
    }
    if (category.length === 0) {
      if (bridge.kind === BridgeErrorKind.Timeout) {
        category = CATEGORY_TIMEOUT;
      } else if (bridge.kind === BridgeErrorKind.Connection) {
        category = CATEGORY_NETWORK;
      } else if (bridge.kind === BridgeErrorKind.Http && bridge.statusCode >= 500) {
        category = CATEGORY_SERVER;
      } else {
        category = CATEGORY_PROTOCOL;
      }
    }
    const retry: boolean = category === CATEGORY_NETWORK || category === CATEGORY_TIMEOUT;
    return { category: category, autoRetry: retry };
  }
  return { category: CATEGORY_PROTOCOL, autoRetry: false };
}
