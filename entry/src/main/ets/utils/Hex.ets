/**
 * Lowercase hex encoding for byte arrays (used by the SHA-256 PoC digest).
 * Kept dependency-free so it can be unit-tested on the host.
 */
export function hexOf(bytes: Uint8Array): string {
  let output: string = '';
  let index: number = 0;
  while (index < bytes.length) {
    const value: number = bytes[index];
    const hi: number = (value >> 4) & 0x0f;
    const lo: number = value & 0x0f;
    output += hi < 10 ? String.fromCharCode(48 + hi) : String.fromCharCode(87 + hi);
    output += lo < 10 ? String.fromCharCode(48 + lo) : String.fromCharCode(87 + lo);
    index += 1;
  }
  return output;
}
