/**
 * Minimal Base64 encoder (RFC 4648, standard alphabet, padded).
 *
 * Same rationale as `utf8.ets`: the auth path must be unit-testable on the host,
 * where `@ohos.util.Base64Helper` is unavailable. Input is a short credential
 * string, so the straightforward implementation is the right one.
 *
 * Decoding is intentionally not provided: the client never decodes Base64.
 */
const ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export function encodeBase64(bytes: Uint8Array): string {
  let output: string = '';
  let index: number = 0;
  while (index < bytes.length) {
    const hasSecond: boolean = index + 1 < bytes.length;
    const hasThird: boolean = index + 2 < bytes.length;
    const b0: number = bytes[index];
    const b1: number = hasSecond ? bytes[index + 1] : 0;
    const b2: number = hasThird ? bytes[index + 2] : 0;

    output += ALPHABET.charAt(b0 >> 2);
    output += ALPHABET.charAt(((b0 & 0x03) << 4) | (b1 >> 4));
    output += hasSecond ? ALPHABET.charAt(((b1 & 0x0f) << 2) | (b2 >> 6)) : '=';
    output += hasThird ? ALPHABET.charAt(b2 & 0x3f) : '=';

    index += 3;
  }
  return output;
}
