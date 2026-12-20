import { describe, it, expect } from '@ohos/hypium';
import {
  BridgeDevice,
  DEFAULT_DEVICE_NAME,
  StoredDeviceState,
  deviceNameIssue,
  displayDeviceName
} from '../main/ets/models/Device';
import {
  BridgeError,
  BridgeErrorKind,
  bridgeErrorFromResponse,
  bridgeProtocolError,
  kindForBridgeStatus
} from '../main/ets/network/BridgeError';
import { PairingCertInfo, PairingGateway, PairingVerifyResult } from '../main/ets/network/BridgeTypes';
import { DeviceCertStore, DevicePersistence, DeviceStore, DeviceTokenStore } from '../main/ets/store/DeviceStore';
import {
  InspectOutcome,
  PairingFlow,
  PairingOutcome,
  PendingPairing,
  PairingQrPayload,
  parsePairingQrPayload
} from '../main/ets/services/PairingFlow';
import { formatFingerprintHex, fingerprintOfCertPem } from '../main/ets/utils/CertFingerprint';
import { sha256Hex } from '../main/ets/utils/Sha256';

const TEST_CERT_PEM: string = [
  '-----BEGIN CERTIFICATE-----',
  'MIIDXDCCAkSgAwIBAgIUFHDCUNU5+KI4/EIQPbnNOMWE9HYwDQYJKoZIhvcNAQEL',
  'BQAwIDEeMBwGA1UEAwwVT3BlbkNvZGVIYXJtb255QnJpZGdlMB4XDTI2MTIyMDA2',
  'MTY0N1oXDTI3MTIyMDA2MTY0N1owIDEeMBwGA1UEAwwVT3BlbkNvZGVIYXJtb255',
  'QnJpZGdlMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA0zQfpk7J+Mkd',
  'FBCxLlKyJEEfTHhsMHUpWyz9VD2mV+rDDtxpT3QGT25oeOdHWY8ZV14Ql8rDtDSj',
  'wsdf3NeNJ5Ecf0OGRnD9nG+xjut4BTWLPPFtpVCcjdGeBOgHiRU5sPsLAgAxwGvm',
  'mWVSk46r6dAUBf1dy7ZDsqNKB/LNEVgonoDHc5qyRtHMWwBQ7yzb+mKeZWBujZGI',
  'jdBgTcWCX2ze6iVuvCqetneKiuw9k0rgd38txL0uAbJEBwVpvNkSJ/cuNnGtbBHf',
  'Bzhr2kRGwUv4LzJesYsAieiZ6LnfuXLCTvhbrKoTjQmPGTdPlP2PrKKksB6YsnL6',
  'oYo6JSKUVwIDAQABo4GNMIGKMB0GA1UdDgQWBBSm7Qkgb0LTN9TAzSbCVQCDsVko',
  'TjAfBgNVHSMEGDAWgBSm7Qkgb0LTN9TAzSbCVQCDsVkoTjAnBgNVHREEIDAehwR/',
  'AAABhwTAqAIagglsb2NhbGhvc3SCBUhhc2VlMA8GA1UdEwEB/wQFMAMBAf8wDgYD',
  'VR0PAQH/BAQDAgKkMA0GCSqGSIb3DQEBCwUAA4IBAQAe8ve7ffdjibHbnanavLrp',
  '1zr/cME/no3yb5sYGoNByGJDsSUzU0dSLCgGmmVILvsYTYjMXvvBBD5Sy/oPJeSA',
  'iBc7tPTvWLTExhqExV9tWyzsa3WirmJFQQEFLHq/8xuJ67Lue0UdHTxMggQBRjpW',
  'suxlvtB7wGAsxs9Oomt9taZbequQQEmoXqa1LJvq7oPwh7C31UN49pJsTIWbbift',
  '3lCn64cBUX3Q5mq89YZRr0I6CAnc67eT1vwSWvFscK6rcX3FGu4NCOtQAaOoVDIE',
  'ZOxEffo0AtJSei8ZgMCnBklEjI4P+0Y6SMoTNMP497htRebh4nRvXM1ja2P9JS7Y',
  '-----END CERTIFICATE-----'
].join('\n');

const TEST_CERT_FP: string = '3f72dbb9c0b67147f3053157334e1dc34beb4afd738e3fafaa896582e9eedf32';
const OTHER_FP: string = '0000000000000000000000000000000000000000000000000000000000000000';

function asciiBytes(text: string): Uint8Array {
  const bytes: Uint8Array = new Uint8Array(text.length);
  let index: number = 0;
  while (index < text.length) {
    bytes[index] = text.charCodeAt(index);
    index += 1;
  }
  return bytes;
}

function copyDevice(device: BridgeDevice): BridgeDevice {
  return {
    id: device.id,
    name: device.name,
    host: device.host,
    port: device.port,
    certFingerprint: device.certFingerprint,
    createdAt: device.createdAt,
    lastConnectedAt: device.lastConnectedAt
  };
}

function makeDevice(id: string, name: string, host: string, port: number): BridgeDevice {
  return {
    id: id,
    name: name,
    host: host,
    port: port,
    certFingerprint: TEST_CERT_FP,
    createdAt: 1700000000000,
    lastConnectedAt: 1700000000000
  };
}

class MemoryDevicePersistence implements DevicePersistence {
  state: StoredDeviceState = { devices: [], currentDeviceId: '' };
  failWrite: boolean = false;

  async read(): Promise<StoredDeviceState> {
    const copy: BridgeDevice[] = [];
    let index: number = 0;
    while (index < this.state.devices.length) {
      copy.push(copyDevice(this.state.devices[index]));
      index += 1;
    }
    return { devices: copy, currentDeviceId: this.state.currentDeviceId };
  }

  async write(state: StoredDeviceState): Promise<void> {
    if (this.failWrite) {
      throw new Error('device persistence write failed');
    }
    const copy: BridgeDevice[] = [];
    let index: number = 0;
    while (index < state.devices.length) {
      copy.push(copyDevice(state.devices[index]));
      index += 1;
    }
    this.state = { devices: copy, currentDeviceId: state.currentDeviceId };
  }
}

class MemoryTokenStore implements DeviceTokenStore {
  tokens: Map<string, string> = new Map<string, string>();
  failSave: boolean = false;

  async save(deviceId: string, token: string): Promise<void> {
    if (this.failSave) {
      throw new Error('token save failed');
    }
    this.tokens.set(deviceId, token);
  }

  async load(deviceId: string): Promise<string> {
    const token: string | undefined = this.tokens.get(deviceId);
    return token === undefined ? '' : token;
  }

  async remove(deviceId: string): Promise<void> {
    this.tokens.delete(deviceId);
  }
}

class MemoryCertStore implements DeviceCertStore {
  certs: Map<string, string> = new Map<string, string>();

  async saveCert(key: string, certPem: string): Promise<string> {
    this.certs.set(key, certPem);
    return this.certPath(key);
  }

  certPath(key: string): string {
    return '/sandbox/bridge_certs/' + key + '.pem';
  }

  async removeCert(key: string): Promise<void> {
    this.certs.delete(key);
  }
}

class FakeGateway implements PairingGateway {
  declaredFingerprint: string = TEST_CERT_FP;
  certPem: string = TEST_CERT_PEM;
  verifyResult: PairingVerifyResult = {
    deviceId: 'dev_1',
    token: 'tok_secret_1',
    bridgeName: '书房台式机',
    protocolVersion: '0.1',
    certFingerprint: TEST_CERT_FP,
    serverTime: '2026-12-20T00:00:00Z'
  };
  fetchError: BridgeError | undefined = undefined;
  verifyError: BridgeError | undefined = undefined;
  verifyCalls: number = 0;
  lastCaPath: string = '';
  lastCode: string = '';
  lastDeviceName: string = '';

  async fetchCertificate(host: string, port: number): Promise<PairingCertInfo> {
    if (this.fetchError !== undefined) {
      throw this.fetchError;
    }
    return { certPem: this.certPem, fingerprint: this.declaredFingerprint };
  }

  async verifyPairing(host: string, port: number, caPath: string, code: string, deviceName: string): Promise<PairingVerifyResult> {
    this.verifyCalls += 1;
    this.lastCaPath = caPath;
    this.lastCode = code;
    this.lastDeviceName = deviceName;
    if (this.verifyError !== undefined) {
      throw this.verifyError;
    }
    return this.verifyResult;
  }

  async ping(host: string, port: number, caPath: string): Promise<boolean> {
    return true;
  }
}

interface FlowFixture {
  flow: PairingFlow;
  gateway: FakeGateway;
  certStore: MemoryCertStore;
  devices: DeviceStore;
  tokens: MemoryTokenStore;
  persistence: MemoryDevicePersistence;
}

function makeFlowFixture(): FlowFixture {
  const gateway: FakeGateway = new FakeGateway();
  const certStore: MemoryCertStore = new MemoryCertStore();
  const tokens: MemoryTokenStore = new MemoryTokenStore();
  const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
  const devices: DeviceStore = new DeviceStore(persistence, tokens);
  const flow: PairingFlow = new PairingFlow(gateway, certStore, devices, (): number => 1700000000000);
  return { flow: flow, gateway: gateway, certStore: certStore, devices: devices, tokens: tokens, persistence: persistence };
}

async function inspectPending(fixture: FlowFixture): Promise<PendingPairing | undefined> {
  const outcome: InspectOutcome = await fixture.flow.inspect('192.168.2.11', 4098);
  return outcome.pending;
}

export default function deviceTest() {
  describe('sha256AndFingerprint', () => {
    it('hashesStandardSha256Vectors', 0, () => {
      expect(sha256Hex(new Uint8Array(0))).assertEqual('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha256Hex(asciiBytes('abc'))).assertEqual('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(sha256Hex(asciiBytes('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')))
        .assertEqual('248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
    });

    it('computesFingerprintOfPemCertificateAndFormatsIt', 0, () => {
      expect(fingerprintOfCertPem(TEST_CERT_PEM)).assertEqual(TEST_CERT_FP);
      expect(fingerprintOfCertPem('not a pem')).assertEqual('');
      expect(formatFingerprintHex('ab12cd')).assertEqual('AB:12:CD');
      expect(formatFingerprintHex(TEST_CERT_FP).length).assertEqual(95);
      expect(formatFingerprintHex(TEST_CERT_FP).startsWith('3F:72:DB')).assertTrue();
    });
  });

  describe('pairingQrParsing', () => {
    it('parsesValidPayload', 0, () => {
      const payload: PairingQrPayload | undefined =
        parsePairingQrPayload('ochb://pair?v=1&host=192.168.2.11&port=4098&code=123456&fp=' + TEST_CERT_FP);
      expect(payload !== undefined).assertTrue();
      if (payload !== undefined) {
        expect(payload.host).assertEqual('192.168.2.11');
        expect(payload.port).assertEqual(4098);
        expect(payload.code).assertEqual('123456');
        expect(payload.fingerprint).assertEqual(TEST_CERT_FP);
      }
    });

    it('rejectsInvalidPayloads', 0, () => {
      expect(parsePairingQrPayload('https://example.com')).assertUndefined();
      expect(parsePairingQrPayload('ochb://pair?v=1&host=192.168.2.11&port=0&code=123456&fp=' + TEST_CERT_FP)).assertUndefined();
      expect(parsePairingQrPayload('ochb://pair?v=1&host=192.168.2.11&port=4098&code=12345&fp=' + TEST_CERT_FP)).assertUndefined();
      expect(parsePairingQrPayload('ochb://pair?v=1&host=192.168.2.11&port=4098&code=123456&fp=xyz')).assertUndefined();
      expect(parsePairingQrPayload('ochb://pair?v=1&host=http://x&port=4098&code=123456&fp=' + TEST_CERT_FP)).assertUndefined();
    });
  });

  describe('pairingFlow', () => {
    it('inspectsAndComputesLocalFingerprint', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      const outcome: InspectOutcome = await fixture.flow.inspect('192.168.2.11', 4098);
      expect(outcome.ok).assertTrue();
      expect(outcome.pending !== undefined).assertTrue();
      if (outcome.pending !== undefined) {
        expect(outcome.pending.fingerprint).assertEqual(TEST_CERT_FP);
        expect(outcome.pending.host).assertEqual('192.168.2.11');
        expect(outcome.pending.port).assertEqual(4098);
      }
    });

    it('rejectsInspectWhenDeclaredFingerprintDiffers', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      fixture.gateway.declaredFingerprint = OTHER_FP;
      const outcome: InspectOutcome = await fixture.flow.inspect('192.168.2.11', 4098);
      expect(outcome.ok).assertFalse();
      expect(outcome.errorCode).assertEqual('fingerprint_mismatch');
    });

    it('mapsInspectTimeoutAndInvalidArguments', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      const badHost: InspectOutcome = await fixture.flow.inspect('http://x', 4098);
      expect(badHost.ok).assertFalse();
      expect(badHost.errorCode).assertEqual('invalid_argument');
      fixture.gateway.fetchError = new BridgeError(BridgeErrorKind.Timeout, 'timeout', 0, 'timeout', true);
      const timedOut: InspectOutcome = await fixture.flow.inspect('192.168.2.11', 4098);
      expect(timedOut.ok).assertFalse();
      expect(timedOut.errorCode).assertEqual('timeout');
    });

    it('completesPairingAndPersistsTokenOnlyThroughTokenStore', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      const pending: PendingPairing | undefined = await inspectPending(fixture);
      expect(pending !== undefined).assertTrue();
      if (pending === undefined) {
        return;
      }
      const outcome: PairingOutcome = await fixture.flow.complete(pending, '123456', 'OpenCode Harmony 手机', TEST_CERT_FP);
      expect(outcome.ok).assertTrue();
      expect(fixture.gateway.verifyCalls).assertEqual(1);
      expect(fixture.gateway.lastCaPath).assertEqual('/sandbox/bridge_certs/pending_1700000000000.pem');
      expect(fixture.gateway.lastCode).assertEqual('123456');
      expect(fixture.gateway.lastDeviceName).assertEqual('OpenCode Harmony 手机');
      expect(fixture.certStore.certs.has('pending_1700000000000')).assertFalse();
      expect(fixture.certStore.certs.has('dev_1')).assertTrue();
      expect(fixture.tokens.tokens.get('dev_1')).assertEqual('tok_secret_1');
      expect(fixture.devices.currentId()).assertEqual('dev_1');
      expect(fixture.persistence.state.devices.length).assertEqual(1);
      const current: BridgeDevice | undefined = fixture.devices.current();
      expect(current !== undefined).assertTrue();
      if (current !== undefined) {
        expect(current.name).assertEqual('书房台式机');
        expect(current.host).assertEqual('192.168.2.11');
        expect(current.port).assertEqual(4098);
        expect(current.certFingerprint).assertEqual(TEST_CERT_FP);
      }
    });

    it('rejectsCompleteWhenExpectedFingerprintDiffers', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      const pending: PendingPairing | undefined = await inspectPending(fixture);
      if (pending === undefined) {
        expect(false).assertTrue();
        return;
      }
      const outcome: PairingOutcome = await fixture.flow.complete(pending, '123456', 'Phone', OTHER_FP);
      expect(outcome.ok).assertFalse();
      expect(outcome.errorCode).assertEqual('fingerprint_mismatch');
      expect(fixture.gateway.verifyCalls).assertEqual(0);
      expect(fixture.devices.list().length).assertEqual(0);
    });

    it('validatesPairingCodeFormatBeforeCallingBridge', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      const pending: PendingPairing | undefined = await inspectPending(fixture);
      if (pending === undefined) {
        expect(false).assertTrue();
        return;
      }
      const outcome: PairingOutcome = await fixture.flow.complete(pending, '12345', 'Phone', TEST_CERT_FP);
      expect(outcome.ok).assertFalse();
      expect(outcome.errorCode).assertEqual('invalid_argument');
      expect(fixture.gateway.verifyCalls).assertEqual(0);
    });

    it('cleansUpTempCertAndReportsAttemptsWhenCodeInvalid', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      fixture.gateway.verifyError = new BridgeError(BridgeErrorKind.Http, 'Pairing code is incorrect', 400,
        'pairing_code_invalid', false, 3);
      const pending: PendingPairing | undefined = await inspectPending(fixture);
      if (pending === undefined) {
        expect(false).assertTrue();
        return;
      }
      const outcome: PairingOutcome = await fixture.flow.complete(pending, '000000', 'Phone', TEST_CERT_FP);
      expect(outcome.ok).assertFalse();
      expect(outcome.errorCode).assertEqual('pairing_code_invalid');
      expect(outcome.attemptsRemaining).assertEqual(3);
      expect(fixture.certStore.certs.has('pending_1700000000000')).assertFalse();
      expect(fixture.devices.list().length).assertEqual(0);
      expect(fixture.tokens.tokens.size).assertEqual(0);
    });

    it('rejectsCompleteWhenVerifiedFingerprintDiffers', 0, async () => {
      const fixture: FlowFixture = makeFlowFixture();
      fixture.gateway.verifyResult = {
        deviceId: 'dev_2',
        token: 'tok_2',
        bridgeName: '电脑',
        protocolVersion: '0.1',
        certFingerprint: OTHER_FP,
        serverTime: ''
      };
      const pending: PendingPairing | undefined = await inspectPending(fixture);
      if (pending === undefined) {
        expect(false).assertTrue();
        return;
      }
      const outcome: PairingOutcome = await fixture.flow.complete(pending, '123456', 'Phone', TEST_CERT_FP);
      expect(outcome.ok).assertFalse();
      expect(outcome.errorCode).assertEqual('fingerprint_mismatch');
      expect(fixture.devices.list().length).assertEqual(0);
      expect(fixture.certStore.certs.has('pending_1700000000000')).assertFalse();
    });
  });

  describe('deviceStore', () => {
    it('loadsEmptyStateAndFallsBackSelection', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      const empty: BridgeDevice[] = await store.load();
      expect(empty.length).assertEqual(0);
      expect(store.current()).assertUndefined();
      expect(store.currentId()).assertEqual('');
      persistence.state = { devices: [makeDevice('d1', 'A', '192.168.2.11', 4098), makeDevice('d2', 'B', '192.168.2.12', 4098)],
        currentDeviceId: 'missing' };
      const loaded: BridgeDevice[] = await store.load();
      expect(loaded.length).assertEqual(2);
      expect(store.currentId()).assertEqual('d1');
    });

    it('addsDevicesPersistsAndSelectsNewest', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      await store.load();
      await store.add(makeDevice('d1', '台式机', '192.168.2.11', 4098), 'tok1');
      expect(store.currentId()).assertEqual('d1');
      expect(tokens.tokens.get('d1')).assertEqual('tok1');
      await store.add(makeDevice('d2', '笔记本', '192.168.2.12', 4098), 'tok2');
      expect(store.list().length).assertEqual(2);
      expect(store.currentId()).assertEqual('d2');
      expect(persistence.state.currentDeviceId).assertEqual('d2');
      expect(await store.tokenFor('d1')).assertEqual('tok1');
      await store.add(makeDevice('d1', '台式机-更新', '192.168.2.11', 4098), 'tok1b');
      expect(store.list().length).assertEqual(2);
      expect(tokens.tokens.get('d1')).assertEqual('tok1b');
      expect(persistence.state.devices.length).assertEqual(2);
    });

    it('doesNotPersistDeviceWhenTokenSaveFails', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      tokens.failSave = true;
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      await store.load();
      let failed: boolean = false;
      try {
        await store.add(makeDevice('d1', '台式机', '192.168.2.11', 4098), 'tok1');
      } catch (error) {
        failed = true;
      }
      expect(failed).assertTrue();
      expect(store.list().length).assertEqual(0);
      expect(persistence.state.devices.length).assertEqual(0);
    });

    it('renamesAndSelectsExistingDevices', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      await store.load();
      await store.add(makeDevice('d1', '台式机', '192.168.2.11', 4098), 'tok1');
      await store.add(makeDevice('d2', '笔记本', '192.168.2.12', 4098), 'tok2');
      expect(await store.rename('d1', '书房电脑')).assertTrue();
      expect(await store.rename('missing', 'X')).assertFalse();
      const current: BridgeDevice | undefined = store.current();
      expect(current !== undefined).assertTrue();
      expect(await store.select('d1')).assertTrue();
      expect(await store.select('missing')).assertFalse();
      expect(store.currentId()).assertEqual('d1');
      const renamed: BridgeDevice | undefined = store.list()[0];
      expect(renamed !== undefined).assertTrue();
      if (renamed !== undefined) {
        expect(renamed.name).assertEqual('书房电脑');
      }
      expect(persistence.state.currentDeviceId).assertEqual('d1');
    });

    it('removesDeviceAndTokenAndReselectsRemaining', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      await store.load();
      await store.add(makeDevice('d1', '台式机', '192.168.2.11', 4098), 'tok1');
      await store.add(makeDevice('d2', '笔记本', '192.168.2.12', 4098), 'tok2');
      await store.remove('d2');
      expect(store.list().length).assertEqual(1);
      expect(tokens.tokens.has('d2')).assertFalse();
      expect(store.currentId()).assertEqual('d1');
      await store.remove('d1');
      expect(store.list().length).assertEqual(0);
      expect(tokens.tokens.has('d1')).assertFalse();
      expect(store.currentId()).assertEqual('');
      expect(store.current()).assertUndefined();
    });

    it('updatesLastConnectedAtBestEffort', 0, async () => {
      const persistence: MemoryDevicePersistence = new MemoryDevicePersistence();
      const tokens: MemoryTokenStore = new MemoryTokenStore();
      const store: DeviceStore = new DeviceStore(persistence, tokens);
      await store.load();
      await store.add(makeDevice('d1', '台式机', '192.168.2.11', 4098), 'tok1');
      await store.touch('d1', 1800000000000);
      expect(persistence.state.devices[0].lastConnectedAt).assertEqual(1800000000000);
      await store.touch('missing', 1800000000000);
      persistence.failWrite = true;
      let threw: boolean = false;
      try {
        await store.touch('d1', 1900000000000);
      } catch (error) {
        threw = true;
      }
      expect(threw).assertFalse();
    });
  });

  describe('deviceHelpersAndBridgeErrors', () => {
    it('displaysFallbackDeviceNameAndValidatesName', 0, () => {
      expect(displayDeviceName('  ')).assertEqual(DEFAULT_DEVICE_NAME);
      expect(displayDeviceName(' 我的电脑 ')).assertEqual('我的电脑');
      expect(deviceNameIssue('')).assertEqual('too_short');
      expect(deviceNameIssue('   ')).assertEqual('too_short');
      expect(deviceNameIssue('电脑')).assertEqual('');
      expect(deviceNameIssue('a'.repeat(33))).assertEqual('too_long');
    });

    it('parsesBridgeErrorEnvelopeWithAttemptsRemaining', 0, () => {
      const err: BridgeError = bridgeErrorFromResponse(400,
        '{"error":{"code":"pairing_code_invalid","message":"Pairing code is incorrect","retryable":false,"details":{"attemptsRemaining":4}}}');
      expect(err.kind).assertEqual(BridgeErrorKind.Http);
      expect(err.code).assertEqual('pairing_code_invalid');
      expect(err.message).assertEqual('Pairing code is incorrect');
      expect(err.attemptsRemaining).assertEqual(4);
      expect(err.retryable).assertFalse();
    });

    it('fallsBackByStatusWhenEnvelopeMissing', 0, () => {
      const unauthorized: BridgeError = bridgeErrorFromResponse(401, 'not json');
      expect(unauthorized.kind).assertEqual(BridgeErrorKind.Config);
      expect(unauthorized.code).assertEqual('invalid_token');
      expect(unauthorized.statusCode).assertEqual(401);
      const unavailable: BridgeError = bridgeErrorFromResponse(503, 'oops');
      expect(unavailable.kind).assertEqual(BridgeErrorKind.Connection);
      expect(unavailable.code).assertEqual('http_503');
      expect(unavailable.message).assertEqual('Bridge responded with HTTP 503');
      expect(unavailable.attemptsRemaining).assertEqual(-1);
      expect(kindForBridgeStatus(429)).assertEqual(BridgeErrorKind.Http);
      expect(kindForBridgeStatus(200)).assertEqual(BridgeErrorKind.Unknown);
      const protocol: BridgeError = bridgeProtocolError('bad response', 200);
      expect(protocol.kind).assertEqual(BridgeErrorKind.Protocol);
      expect(protocol.code).assertEqual('protocol_error');
      expect(protocol.statusCode).assertEqual(200);
    });
  });
}
