import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { DeviceCertStore } from '../store/DeviceStore';

function safeKey(key: string): string {
  let output: string = '';
  let index: number = 0;
  while (index < key.length) {
    const ch: string = key.charAt(index);
    const code: number = key.charCodeAt(index);
    const allowed: boolean = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
      || ch === '_' || ch === '-';
    output += allowed ? ch : '_';
    index += 1;
  }
  return output.length > 0 ? output : 'cert';
}

/** Stores pinned Bridge certificates as PEM files in the app sandbox (used as HttpRequestOptions.caPath). */
export class BridgeCertStore implements DeviceCertStore {
  private readonly dir: string;

  constructor(context: common.Context) {
    this.dir = context.filesDir + '/bridge_certs';
  }

  private ensureDir(): void {
    if (!fileIo.accessSync(this.dir)) {
      fileIo.mkdirSync(this.dir, true);
    }
  }

  certPath(key: string): string {
    return this.dir + '/' + safeKey(key) + '.pem';
  }

  async saveCert(key: string, certPem: string): Promise<string> {
    this.ensureDir();
    const path: string = this.certPath(key);
    const file: fileIo.File = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, certPem);
    } finally {
      fileIo.closeSync(file);
    }
    return path;
  }

  async removeCert(key: string): Promise<void> {
    const path: string = this.certPath(key);
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (error) {
      // best-effort cleanup
    }
  }
}
