export class BridgeError extends Error {
  constructor(status: number, code: string, message: string, retryable: boolean = false,
    details?: Record<string, unknown>) {
    super(message);
    this.name = 'BridgeError';
    this.status = status;
    this.code = code;
    this.retryable = retryable;
    if (details !== undefined) {
      this.details = details;
    }
  }
}
