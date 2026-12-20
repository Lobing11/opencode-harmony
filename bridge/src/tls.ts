import { X509Certificate } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export interface TlsMaterial {
  certPath: string;
  keyPath: string;
  certPem: string;
  keyPem: string;
  fingerprint: string;
  generated: boolean;
}

/** SHA-256 of the DER certificate as lowercase hex (64 chars). */
export function fingerprintOfCertPem(certPem: string): string {
  const x509 = new X509Certificate(certPem);
  return x509.fingerprint256.replace(/:/g, '').toLowerCase();
}

/** Formats a 64-char hex fingerprint as colon-separated uppercase pairs. */
export function formatFingerprintGroups(fingerprint: string): string {
  const groups: string[] = [];
  for (let i = 0; i < fingerprint.length; i += 2) {
    groups.push(fingerprint.substring(i, i + 2).toUpperCase());
  }
  return groups.join(':');
}

export function collectLanIpv4Addresses(): string[] {
  const addresses: string[] = ['127.0.0.1'];
  const ifaces = os.networkInterfaces();
  const names = Object.keys(ifaces);
  for (const name of names) {
    const list = ifaces[name] ?? [];
    for (const item of list) {
      if (item.family === 'IPv4' && !item.internal && item.address.length > 0 && !addresses.includes(item.address)) {
        addresses.push(item.address);
      }
    }
  }
  return addresses;
}

/**
 * Loads supplied cert/key PEM files, or loads/generates the Bridge
 * self-signed certificate under <dataDir>/certs. The self-signed cert has
 * CA:TRUE and SAN entries for 127.0.0.1, the current LAN IPv4 addresses,
 * localhost and the hostname so phones can pin it through HttpRequestOptions.caPath.
 */
export function ensureTlsMaterial(dataDir: string, suppliedCertPath?: string, suppliedKeyPath?: string,
  regenerate: boolean = false): TlsMaterial {
  if (suppliedCertPath && suppliedKeyPath) {
    const certPem = fs.readFileSync(suppliedCertPath, 'utf8');
    const keyPem = fs.readFileSync(suppliedKeyPath, 'utf8');
    return {
      certPath: suppliedCertPath,
      keyPath: suppliedKeyPath,
      certPem: certPem,
      keyPem: keyPem,
      fingerprint: fingerprintOfCertPem(certPem),
      generated: false
    };
  }
  const certDir = path.join(dataDir, 'certs');
  const certPath = path.join(certDir, 'bridge-cert.pem');
  const keyPath = path.join(certDir, 'bridge-key.pem');
  if (!regenerate && fs.existsSync(certPath) && fs.existsSync(keyPath)) {
    const certPem = fs.readFileSync(certPath, 'utf8');
    const keyPem = fs.readFileSync(keyPath, 'utf8');
    return {
      certPath: certPath,
      keyPath: keyPath,
      certPem: certPem,
      keyPem: keyPem,
      fingerprint: fingerprintOfCertPem(certPem),
      generated: false
    };
  }
  fs.mkdirSync(certDir, { recursive: true });
  const ips = collectLanIpv4Addresses();
  const sanParts: string[] = ips.map((ip: string) => 'IP:' + ip);
  sanParts.push('DNS:localhost');
  const hostName = os.hostname();
  if (hostName && /^[A-Za-z0-9.-]+$/.test(hostName)) {
    sanParts.push('DNS:' + hostName);
  }
  const args = [
    'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
    '-keyout', keyPath, '-out', certPath,
    '-days', '365',
    '-subj', '/CN=OpenCodeHarmonyBridge',
    '-addext', 'subjectAltName=' + sanParts.join(','),
    '-addext', 'basicConstraints=critical,CA:TRUE',
    '-addext', 'keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign'
  ];
  const result = spawnSync('openssl', args, { encoding: 'utf8' });
  if (result.error !== undefined) {
    throw new Error('Unable to run openssl to generate the Bridge certificate (pass --cert/--key to supply one): ' + result.error.message);
  }
  if (result.status !== 0) {
    throw new Error('openssl failed to generate the Bridge certificate: ' + (result.stderr || '').trim());
  }
  try {
    fs.chmodSync(keyPath, 0o600);
  } catch (chmodError) {
    // best effort on platforms without POSIX permissions
  }
  const certPem = fs.readFileSync(certPath, 'utf8');
  const keyPem = fs.readFileSync(keyPath, 'utf8');
  return {
    certPath: certPath,
    keyPath: keyPath,
    certPem: certPem,
    keyPem: keyPem,
    fingerprint: fingerprintOfCertPem(certPem),
    generated: true
  };
}
