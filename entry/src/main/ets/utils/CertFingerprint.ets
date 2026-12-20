import { pemToDer } from './Pem';
import { sha256Hex } from './Sha256';

/** SHA-256 fingerprint of a PEM certificate's DER bytes (lowercase hex, 64 chars); '' if invalid. */
export function fingerprintOfCertPem(pem: string): string {
  const der: Uint8Array | undefined = pemToDer(pem);
  if (der === undefined) {
    return '';
  }
  return sha256Hex(der);
}

/** Formats a 64-char hex fingerprint as colon-separated uppercase pairs for confirmation UI. */
export function formatFingerprintHex(fingerprint: string): string {
  let output: string = '';
  let index: number = 0;
  while (index < fingerprint.length) {
    if (index > 0 && index % 2 === 0) {
      output += ':';
    }
    output += fingerprint.charAt(index).toUpperCase();
    index += 1;
  }
  return output;
}
