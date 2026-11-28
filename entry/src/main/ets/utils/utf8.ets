/**
 * Minimal UTF-8 encoder.
 *
 * Why not `@ohos.util.TextEncoder`? The Basic-auth header is built from a string
 * that can contain non-ASCII passwords, and the encoding must be verifiable in
 * host-side unit tests. Local unit tests run without the device runtime, so the
 * auth path stays free of platform modules by design. The payload here is a few
 * dozen bytes, so a hand-rolled encoder costs nothing.
 *
 * Behaviour: unpaired surrogates are encoded as U+FFFD so the output is always
 * valid UTF-8 (a broken password must not produce a silently corrupted header).
 */
export function encodeUtf8(text: string): Uint8Array {
  const bytes: number[] = [];
  let i: number = 0;
  while (i < text.length) {
    let codePoint: number = text.charCodeAt(i);
    if (codePoint >= 0xd800 && codePoint <= 0xdbff && i + 1 < text.length) {
      const low: number = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        codePoint = 0x10000 + ((codePoint - 0xd800) << 10) + (low - 0xdc00);
        i += 2;
      } else {
        codePoint = 0xfffd;
        i += 1;
      }
    } else if (codePoint >= 0xd800 && codePoint <= 0xdfff) {
      codePoint = 0xfffd;
      i += 1;
    } else {
      i += 1;
    }

    if (codePoint < 0x80) {
      bytes.push(codePoint);
    } else if (codePoint < 0x800) {
      bytes.push(0xc0 | (codePoint >> 6));
      bytes.push(0x80 | (codePoint & 0x3f));
    } else if (codePoint < 0x10000) {
      bytes.push(0xe0 | (codePoint >> 12));
      bytes.push(0x80 | ((codePoint >> 6) & 0x3f));
      bytes.push(0x80 | (codePoint & 0x3f));
    } else {
      bytes.push(0xf0 | (codePoint >> 18));
      bytes.push(0x80 | ((codePoint >> 12) & 0x3f));
      bytes.push(0x80 | ((codePoint >> 6) & 0x3f));
      bytes.push(0x80 | (codePoint & 0x3f));
    }
  }

  const encoded: Uint8Array = new Uint8Array(bytes.length);
  for (let index = 0; index < bytes.length; index++) {
    encoded[index] = bytes[index];
  }
  return encoded;
}
