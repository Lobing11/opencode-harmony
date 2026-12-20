/**
 * Display helpers for the V1.1 file-transfer PoC. Pure functions so they can
 * be covered by host unit tests.
 */
export function formatBytes(bytes: number): string {
  if (bytes < 0 || !isFinite(bytes)) {
    return '0 B';
  }
  if (bytes < 1024) {
    return `${Math.round(bytes)} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  }
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

export function progressPercent(copiedBytes: number, totalBytes: number): number {
  if (!isFinite(totalBytes) || totalBytes <= 0 || !isFinite(copiedBytes) || copiedBytes <= 0) {
    return 0;
  }
  if (copiedBytes >= totalBytes) {
    return 100;
  }
  return Math.floor((copiedBytes * 100) / totalBytes);
}
