import { decodeBase64 } from './base64';

/** Extracts and decodes the DER bytes from a PEM certificate (base64 body between BEGIN/END). */
export function pemToDer(pem: string): Uint8Array | undefined {
  const lines: string[] = pem.split('\n');
  let collecting: boolean = false;
  let body: string = '';
  let index: number = 0;
  while (index < lines.length) {
    const line: string = lines[index].trim();
    if (line.startsWith('-----BEGIN')) {
      collecting = true;
    } else if (line.startsWith('-----END')) {
      break;
    } else if (collecting && line.length > 0) {
      body += line;
    }
    index += 1;
  }
  if (!collecting || body.length === 0) {
    return undefined;
  }
  const bytes: Uint8Array = decodeBase64(body);
  return bytes.length > 0 ? bytes : undefined;
}
