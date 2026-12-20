import { hexOf } from './Hex';

const K: number[] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];

function rotr(value: number, bits: number): number {
  return ((value >>> bits) | (value << (32 - bits))) >>> 0;
}

/** Pure SHA-256 (FIPS 180-4) returning lowercase hex; used for certificate fingerprints. */
export function sha256Hex(data: Uint8Array): string {
  const paddedLength: number = (((data.length + 9) + 63) >> 6) << 6;
  const msg: Uint8Array = new Uint8Array(paddedLength);
  msg.set(data, 0);
  msg[data.length] = 0x80;
  const bitLengthLow: number = (data.length * 8) >>> 0;
  const bitLengthHigh: number = Math.floor(data.length / 0x20000000);
  msg[paddedLength - 8] = (bitLengthHigh >>> 24) & 0xff;
  msg[paddedLength - 7] = (bitLengthHigh >>> 16) & 0xff;
  msg[paddedLength - 6] = (bitLengthHigh >>> 8) & 0xff;
  msg[paddedLength - 5] = bitLengthHigh & 0xff;
  msg[paddedLength - 4] = (bitLengthLow >>> 24) & 0xff;
  msg[paddedLength - 3] = (bitLengthLow >>> 16) & 0xff;
  msg[paddedLength - 2] = (bitLengthLow >>> 8) & 0xff;
  msg[paddedLength - 1] = bitLengthLow & 0xff;

  let h0: number = 0x6a09e667;
  let h1: number = 0xbb67ae85;
  let h2: number = 0x3c6ef372;
  let h3: number = 0xa54ff53a;
  let h4: number = 0x510e527f;
  let h5: number = 0x9b05688c;
  let h6: number = 0x1f83d9ab;
  let h7: number = 0x5be0cd19;
  const w: number[] = new Array<number>(64).fill(0);
  let offset: number = 0;
  while (offset < paddedLength) {
    let i: number = 0;
    while (i < 16) {
      const j: number = offset + i * 4;
      w[i] = (((msg[j] << 24) | (msg[j + 1] << 16) | (msg[j + 2] << 8) | msg[j + 3]) >>> 0);
      i += 1;
    }
    while (i < 64) {
      const s0: number = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1: number = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      i += 1;
    }
    let a: number = h0;
    let b: number = h1;
    let c: number = h2;
    let d: number = h3;
    let e: number = h4;
    let f: number = h5;
    let g: number = h6;
    let h: number = h7;
    i = 0;
    while (i < 64) {
      const s1: number = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch: number = (e & f) ^ ((~e) & g);
      const temp1: number = (h + s1 + ch + K[i] + w[i]) >>> 0;
      const s0: number = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj: number = (a & b) ^ (a & c) ^ (b & c);
      const temp2: number = (s0 + maj) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
      i += 1;
    }
    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
    offset += 64;
  }
  const out: Uint8Array = new Uint8Array(32);
  const words: number[] = [h0, h1, h2, h3, h4, h5, h6, h7];
  let k: number = 0;
  while (k < 8) {
    const value: number = words[k];
    out[k * 4] = (value >>> 24) & 0xff;
    out[k * 4 + 1] = (value >>> 16) & 0xff;
    out[k * 4 + 2] = (value >>> 8) & 0xff;
    out[k * 4 + 3] = value & 0xff;
    k += 1;
  }
  return hexOf(out);
}

/**
 * Incremental SHA-256 for streaming files/network chunks without holding the
 * whole payload in memory. `digestHex()` finalizes the state (call once).
 */
export class Sha256Hasher {
  private h0: number = 0x6a09e667;
  private h1: number = 0xbb67ae85;
  private h2: number = 0x3c6ef372;
  private h3: number = 0xa54ff53a;
  private h4: number = 0x510e527f;
  private h5: number = 0x9b05688c;
  private h6: number = 0x1f83d9ab;
  private h7: number = 0x5be0cd19;
  private block: Uint8Array = new Uint8Array(64);
  private blockLength: number = 0;
  private totalBytes: number = 0;
  private w: number[] = new Array<number>(64).fill(0);

  update(data: Uint8Array): void {
    let offset: number = 0;
    const length: number = data.length;
    while (offset < length) {
      if (this.blockLength === 64) {
        this.compress(this.block, 0);
        this.blockLength = 0;
      }
      const space: number = 64 - this.blockLength;
      const remaining: number = length - offset;
      const take: number = remaining < space ? remaining : space;
      let index: number = 0;
      while (index < take) {
        this.block[this.blockLength + index] = data[offset + index];
        index += 1;
      }
      this.blockLength += take;
      this.totalBytes += take;
      offset += take;
      if (this.blockLength === 64) {
        this.compress(this.block, 0);
        this.blockLength = 0;
      }
    }
  }

  digestHex(): string {
    const bitLengthLow: number = (this.totalBytes * 8) >>> 0;
    const bitLengthHigh: number = Math.floor(this.totalBytes / 0x20000000) >>> 0;
    const pad: Uint8Array = new Uint8Array(128);
    let index: number = 0;
    while (index < this.blockLength) {
      pad[index] = this.block[index];
      index += 1;
    }
    pad[this.blockLength] = 0x80;
    const totalPadLength: number = this.blockLength < 56 ? 64 : 128;
    pad[totalPadLength - 8] = (bitLengthHigh >>> 24) & 0xff;
    pad[totalPadLength - 7] = (bitLengthHigh >>> 16) & 0xff;
    pad[totalPadLength - 6] = (bitLengthHigh >>> 8) & 0xff;
    pad[totalPadLength - 5] = bitLengthHigh & 0xff;
    pad[totalPadLength - 4] = (bitLengthLow >>> 24) & 0xff;
    pad[totalPadLength - 3] = (bitLengthLow >>> 16) & 0xff;
    pad[totalPadLength - 2] = (bitLengthLow >>> 8) & 0xff;
    pad[totalPadLength - 1] = bitLengthLow & 0xff;
    this.compress(pad, 0);
    if (totalPadLength === 128) {
      this.compress(pad, 64);
    }
    const out: Uint8Array = new Uint8Array(32);
    const words: number[] = [this.h0, this.h1, this.h2, this.h3, this.h4, this.h5, this.h6, this.h7];
    let k: number = 0;
    while (k < 8) {
      const value: number = words[k];
      out[k * 4] = (value >>> 24) & 0xff;
      out[k * 4 + 1] = (value >>> 16) & 0xff;
      out[k * 4 + 2] = (value >>> 8) & 0xff;
      out[k * 4 + 3] = value & 0xff;
      k += 1;
    }
    return hexOf(out);
  }

  private compress(block: Uint8Array, base: number): void {
    const w: number[] = this.w;
    let i: number = 0;
    while (i < 16) {
      const j: number = base + i * 4;
      w[i] = (((block[j] << 24) | (block[j + 1] << 16) | (block[j + 2] << 8) | block[j + 3]) >>> 0);
      i += 1;
    }
    while (i < 64) {
      const s0: number = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1: number = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      i += 1;
    }
    let a: number = this.h0;
    let b: number = this.h1;
    let c: number = this.h2;
    let d: number = this.h3;
    let e: number = this.h4;
    let f: number = this.h5;
    let g: number = this.h6;
    let h: number = this.h7;
    i = 0;
    while (i < 64) {
      const s1: number = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch: number = (e & f) ^ ((~e) & g);
      const temp1: number = (h + s1 + ch + K[i] + w[i]) >>> 0;
      const s0: number = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj: number = (a & b) ^ (a & c) ^ (b & c);
      const temp2: number = (s0 + maj) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
      i += 1;
    }
    this.h0 = (this.h0 + a) >>> 0;
    this.h1 = (this.h1 + b) >>> 0;
    this.h2 = (this.h2 + c) >>> 0;
    this.h3 = (this.h3 + d) >>> 0;
    this.h4 = (this.h4 + e) >>> 0;
    this.h5 = (this.h5 + f) >>> 0;
    this.h6 = (this.h6 + g) >>> 0;
    this.h7 = (this.h7 + h) >>> 0;
  }
}
