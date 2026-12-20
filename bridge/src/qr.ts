import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const qrcodeFactory = require('../vendor/qrcode-generator.cjs');

/**
 * Renders a QR code for the given payload as terminal-friendly lines using
 * two-character blocks (quiet zone of 2 modules). Uses the vendored MIT
 * qrcode-generator library (see bridge/vendor/qrcode-generator.LICENSE.txt).
 */
export function renderQrAscii(text: string): string[] {
  const qr = qrcodeFactory(0, 'M');
  qr.addData(text);
  qr.make();
  const count: number = qr.getModuleCount();
  const quiet = 2;
  const total: number = count + quiet * 2;
  const lines: string[] = [];
  for (let row = 0; row < total; row++) {
    let line = '';
    for (let col = 0; col < total; col++) {
      const r = row - quiet;
      const c = col - quiet;
      const dark = r >= 0 && c >= 0 && r < count && c < count && qr.isDark(r, c);
      line += dark ? '██' : '  ';
    }
    lines.push(line);
  }
  return lines;
}
