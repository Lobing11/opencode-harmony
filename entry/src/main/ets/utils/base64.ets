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

export function decodeBase64(text: string): Uint8Array {
  const alphabet: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const values: number[] = [];
  let i: number = 0;
  while (i < text.length) {
    const ch: string = text.charAt(i);
    if (ch === '=') {
      break;
    }
    const v: number = alphabet.indexOf(ch);
    if (v >= 0) {
      values.push(v);
    }
    i += 1;
  }
  const outLength: number = Math.floor(values.length * 3 / 4);
  const out: Uint8Array = new Uint8Array(outLength);
  let o: number = 0;
  let k: number = 0;
  while (k + 3 < values.length) {
    const n: number = (values[k] << 18) | (values[k + 1] << 12) | (values[k + 2] << 6) | values[k + 3];
    out[o] = (n >> 16) & 0xff;
    out[o + 1] = (n >> 8) & 0xff;
    out[o + 2] = n & 0xff;
    o += 3;
    k += 4;
  }
  const rem: number = values.length - k;
  if (rem === 2) {
    const n2: number = (values[k] << 18) | (values[k + 1] << 12);
    out[o] = (n2 >> 16) & 0xff;
  } else if (rem === 3) {
    const n3: number = (values[k] << 18) | (values[k + 1] << 12) | (values[k + 2] << 6);
    out[o] = (n3 >> 16) & 0xff;
    out[o + 1] = (n3 >> 8) & 0xff;
  }
  return out.slice(0, o);
}
