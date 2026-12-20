import { describe, it, expect } from '@ohos/hypium';
import { encodeUtf8 } from '../main/ets/utils/utf8';
import { encodeBase64 } from '../main/ets/utils/base64';
import { buildAuthorizationHeader, buildCredentialHeader, buildRequestHeaders, OPENCODE_USERNAME } from '../main/ets/network/BasicAuth';
import {
  AddressIssue,
  buildRequestUrl,
  DEFAULT_PORT,
  isValidIpv4,
  isValidPort,
  normalizeBaseUrl,
  PasswordIssue,
  PortIssue,
  ServerConfigValidation,
  validateAddress,
  validatePassword,
  validatePortText,
  validateServerConfig
} from '../main/ets/network/ServerAddress';
import {
  kindForHttpCode,
  kindForStatus,
  OpenCodeError,
  OpenCodeErrorKind,
  parseServerErrorBody,
  ServerErrorDetail,
  serverDetailOf
} from '../main/ets/network/OpenCodeError';
import { OpenCodeClient } from '../main/ets/network/OpenCodeClient';

function bytesToText(bytes: Uint8Array): string {
  let text: string = '';
  for (let index = 0; index < bytes.length; index++) {
    text += (index === 0 ? '' : ',') + bytes[index].toString();
  }
  return text;
}

function textToBytes(text: string): Uint8Array {
  const bytes: Uint8Array = new Uint8Array(text.length);
  for (let index = 0; index < text.length; index++) {
    bytes[index] = text.charCodeAt(index);
  }
  return bytes;
}

function throws(fn: () => void): boolean {
  try {
    fn();
    return false;
  } catch (error) {
    return true;
  }
}

export default function networkTest() {
  describe('utf8', () => {
    it('encodes ASCII in one byte', 0, () => {
      expect(bytesToText(encodeUtf8('A'))).assertEqual('65');
      expect(bytesToText(encodeUtf8(''))).assertEqual('');
    });

    it('encodes CJK in three bytes', 0, () => {
      expect(bytesToText(encodeUtf8('中'))).assertEqual('228,184,173');
    });

    it('encodes an emoji surrogate pair in four bytes', 0, () => {
      expect(bytesToText(encodeUtf8('🔒'))).assertEqual('240,159,148,146');
    });

    it('encodes Latin-1 accented characters in two bytes', 0, () => {
      expect(bytesToText(encodeUtf8('é'))).assertEqual('195,169');
    });

    it('replaces a lone surrogate instead of emitting invalid UTF-8', 0, () => {
      expect(bytesToText(encodeUtf8('\uD800'))).assertEqual('239,191,189');
    });
  });

  describe('base64', () => {
    it('encodes an empty input as an empty string', 0, () => {
      expect(encodeBase64(textToBytes(''))).assertEqual('');
    });

    it('pads one remaining byte with two equals signs', 0, () => {
      expect(encodeBase64(textToBytes('f'))).assertEqual('Zg==');
    });

    it('pads two remaining bytes with one equals sign', 0, () => {
      expect(encodeBase64(textToBytes('fo'))).assertEqual('Zm8=');
    });

    it('encodes full groups without padding', 0, () => {
      expect(encodeBase64(textToBytes('foo'))).assertEqual('Zm9v');
      expect(encodeBase64(textToBytes('foob'))).assertEqual('Zm9vYg==');
    });
  });

  describe('basicAuth', () => {
    it('uses the fixed OpenCode username', 0, () => {
      expect(OPENCODE_USERNAME).assertEqual('opencode');
    });

    it('builds the header for an ASCII password', 0, () => {
      expect(buildCredentialHeader('secret')).assertEqual('Basic b3BlbmNvZGU6c2VjcmV0');
    });

    it('builds the header for an empty password', 0, () => {
      expect(buildCredentialHeader('')).assertEqual('Basic b3BlbmNvZGU6');
    });

    it('builds the header for a CJK password without mojibake', 0, () => {
      expect(buildCredentialHeader('密码123')).assertEqual('Basic b3BlbmNvZGU65a+G56CBMTIz');
    });

    it('builds the header for a password containing an emoji', 0, () => {
      expect(buildCredentialHeader('🔒')).assertEqual('Basic b3BlbmNvZGU68J+Ukg==');
    });

    it('builds the header for a mixed Latin-1 password', 0, () => {
      expect(buildCredentialHeader('pä55wörd')).assertEqual('Basic b3BlbmNvZGU6cMOkNTV3w7ZyZA==');
    });

    it('separates username and password with a single colon', 0, () => {
      expect(buildAuthorizationHeader('u', 'p')).assertEqual('Basic dTpw');
    });

    it('rejects an empty username', 0, () => {
      expect(throws(() => buildAuthorizationHeader('', 'secret'))).assertTrue();
    });

    it('sends the credential together with the JSON headers', 0, () => {
      const headers: Record<string, string> = buildRequestHeaders('secret');
      expect(headers['Authorization']).assertEqual('Basic b3BlbmNvZGU6c2VjcmV0');
      expect(headers['Accept']).assertEqual('application/json');
      expect(headers['Content-Type']).assertEqual('application/json');
    });

    it('never puts the password in the header set in clear text', 0, () => {
      const headers: Record<string, string> = buildRequestHeaders('secret');
      expect(JSON.stringify(headers).indexOf('secret') === -1).assertTrue();
    });
  });

  describe('serverAddress', () => {
    it('defaults to the OpenCode Server port', 0, () => {
      expect(DEFAULT_PORT).assertEqual(4096);
    });

    it('builds a base URL from a bare host', 0, () => {
      expect(normalizeBaseUrl('192.168.1.50', 4096)).assertEqual('http://192.168.1.50:4096');
    });

    it('tolerates surrounding spaces', 0, () => {
      expect(normalizeBaseUrl(' 192.168.1.50 ', 4096)).assertEqual('http://192.168.1.50:4096');
    });

    it('tolerates a scheme and a trailing slash', 0, () => {
      expect(normalizeBaseUrl('http://192.168.1.50:4096/', 4096)).assertEqual('http://192.168.1.50:4096');
    });

    it('lets an explicit port in the address win', 0, () => {
      expect(normalizeBaseUrl('192.168.1.50:8080', 4096)).assertEqual('http://192.168.1.50:8080');
    });

    it('rejects an empty address', 0, () => {
      expect(throws(() => normalizeBaseUrl('', 4096))).assertTrue();
    });

    it('rejects an out of range port', 0, () => {
      expect(throws(() => normalizeBaseUrl('192.168.1.50', 0))).assertTrue();
      expect(throws(() => normalizeBaseUrl('192.168.1.50', 70000))).assertTrue();
      expect(isValidPort(4096)).assertTrue();
      expect(isValidPort(65536)).assertFalse();
    });

    it('rejects HTTPS instead of silently downgrading', 0, () => {
      expect(throws(() => normalizeBaseUrl('https://192.168.1.50', 4096))).assertTrue();
    });

    it('joins paths with exactly one slash', 0, () => {
      const base: string = 'http://192.168.1.50:4096';
      expect(buildRequestUrl(base, '/api/info')).assertEqual('http://192.168.1.50:4096/api/info');
      expect(buildRequestUrl(base, 'api/info')).assertEqual('http://192.168.1.50:4096/api/info');
      expect(buildRequestUrl(base, '/api/session?limit=20')).assertEqual('http://192.168.1.50:4096/api/session?limit=20');
    });
  });

  describe('errorMapping', () => {
    it('classifies HTTP statuses', 0, () => {
      expect(kindForStatus(400)).assertEqual(OpenCodeErrorKind.InvalidRequest);
      expect(kindForStatus(401)).assertEqual(OpenCodeErrorKind.Unauthorized);
      expect(kindForStatus(403)).assertEqual(OpenCodeErrorKind.Forbidden);
      expect(kindForStatus(404)).assertEqual(OpenCodeErrorKind.NotFound);
      expect(kindForStatus(409)).assertEqual(OpenCodeErrorKind.Conflict);
      expect(kindForStatus(418)).assertEqual(OpenCodeErrorKind.Server);
      expect(kindForStatus(429)).assertEqual(OpenCodeErrorKind.RateLimited);
      expect(kindForStatus(500)).assertEqual(OpenCodeErrorKind.Server);
      expect(kindForStatus(502)).assertEqual(OpenCodeErrorKind.ServerUnavailable);
      expect(kindForStatus(503)).assertEqual(OpenCodeErrorKind.ServerUnavailable);
      expect(kindForStatus(504)).assertEqual(OpenCodeErrorKind.ServerUnavailable);
      expect(kindForStatus(302)).assertEqual(OpenCodeErrorKind.Unknown);
    });

    it('parses OpenCode error envelopes', 0, () => {
      const detail: ServerErrorDetail = parseServerErrorBody('{"_tag":"ConflictError","message":"  already exists  "}');
      expect(detail.tag).assertEqual('ConflictError');
      expect(detail.message).assertEqual('already exists');
    });

    it('ignores malformed or non-string error bodies', 0, () => {
      expect(parseServerErrorBody('').message).assertEqual('');
      expect(parseServerErrorBody('not json').message).assertEqual('');
      expect(parseServerErrorBody('{"_tag":123,"message":456}').tag).assertEqual('');
      expect(parseServerErrorBody('{"_tag":123,"message":456}').message).assertEqual('');
      expect(parseServerErrorBody(new ArrayBuffer(4)).message).assertEqual('');
      expect(parseServerErrorBody('null').message).assertEqual('');
    });

    it('carries server envelope detail and truncates display detail', 0, () => {
      const error: OpenCodeError = new OpenCodeError(
        OpenCodeErrorKind.Conflict, 'already exists', 409, 'ConflictError', 'already exists'
      );
      expect(error.serverTag).assertEqual('ConflictError');
      expect(error.serverMessage).assertEqual('already exists');
      expect(serverDetailOf(error)).assertEqual('already exists');
      expect(serverDetailOf(new OpenCodeError(OpenCodeErrorKind.Server, 'HTTP 500', 500))).assertEqual('');
      expect(serverDetailOf('not an error')).assertEqual('');
      const longMessage: string = 'x'.repeat(240);
      const longError: OpenCodeError = new OpenCodeError(
        OpenCodeErrorKind.Server, 'err', 500, 'Err', longMessage
      );
      expect(serverDetailOf(longError).length).assertEqual(201);
    });

    it('classifies transport error codes from the SDK', 0, () => {
      expect(kindForHttpCode(2300028)).assertEqual(OpenCodeErrorKind.Timeout);
      expect(kindForHttpCode(2300006)).assertEqual(OpenCodeErrorKind.Connection);
      expect(kindForHttpCode(2300007)).assertEqual(OpenCodeErrorKind.Connection);
      expect(kindForHttpCode(201)).assertEqual(OpenCodeErrorKind.Config);
      expect(kindForHttpCode(2300008)).assertEqual(OpenCodeErrorKind.Protocol);
      expect(kindForHttpCode(999999)).assertEqual(OpenCodeErrorKind.Unknown);
    });

    it('treats a cleartext block as a configuration problem', 0, () => {
      // 2300997 observed on device when network_config.json denies the host.
      expect(kindForHttpCode(2300997)).assertEqual(OpenCodeErrorKind.Config);
    });

    it('carries the status code and a readable kind', 0, () => {
      const error: OpenCodeError = new OpenCodeError(OpenCodeErrorKind.Unauthorized, 'bad password', 401);
      expect(error.kind).assertEqual(OpenCodeErrorKind.Unauthorized);
      expect(error.statusCode).assertEqual(401);
      expect(error.name).assertEqual('OpenCodeError');
    });
  });

  describe('client', () => {
    it('normalises the address supplied as a user setting', 0, () => {
      const client: OpenCodeClient = new OpenCodeClient({
        address: ' http://192.168.1.50:4096/ ',
        password: 'secret'
      });
      expect(client.getBaseUrl()).assertEqual('http://192.168.1.50:4096');
    });

    it('defaults the port to the OpenCode Server port', 0, () => {
      const client: OpenCodeClient = new OpenCodeClient({ address: '192.168.1.50', password: 'secret' });
      expect(client.getBaseUrl()).assertEqual('http://192.168.1.50:4096');
    });

    it('refuses a misconfigured address at construction time', 0, () => {
      let failed: boolean = false;
      try {
        new OpenCodeClient({ address: '', password: 'secret' });
      } catch (error) {
        failed = true;
      }
      expect(failed).assertTrue();
    });
  });

  describe('ipv4Validation', () => {
    it('accepts dotted quad addresses', 0, () => {
      expect(isValidIpv4('192.168.1.50')).assertTrue();
      expect(isValidIpv4('0.0.0.0')).assertTrue();
      expect(isValidIpv4('255.255.255.255')).assertTrue();
      expect(isValidIpv4('10.0.0.1')).assertTrue();
    });

    it('rejects octets above 255 or with the wrong count', 0, () => {
      expect(isValidIpv4('256.1.1.1')).assertFalse();
      expect(isValidIpv4('192.168.1')).assertFalse();
      expect(isValidIpv4('192.168.1.1.1')).assertFalse();
      expect(isValidIpv4('192.168.1.')).assertFalse();
      expect(isValidIpv4('')).assertFalse();
    });

    it('rejects non-numeric and ambiguous octets', 0, () => {
      expect(isValidIpv4('192.168.1.a')).assertFalse();
      expect(isValidIpv4('192.168.-1.1')).assertFalse();
      expect(isValidIpv4('192.168.01.1')).assertFalse();
      expect(isValidIpv4(' 192.168.1.1')).assertFalse();
      expect(isValidIpv4('192.168.1.1 ')).assertFalse();
    });
  });

  describe('serverConfigValidation', () => {
    it('accepts a valid address, port and password', 0, () => {
      expect(validateAddress('192.168.1.50')).assertEqual(AddressIssue.None);
      expect(validateAddress(' 192.168.1.50 ')).assertEqual(AddressIssue.None);
      expect(validatePortText('4096')).assertEqual(PortIssue.None);
      expect(validatePortText(' 65535 ')).assertEqual(PortIssue.None);
      expect(validatePortText('1')).assertEqual(PortIssue.None);
      expect(validatePassword('secret')).assertEqual(PasswordIssue.None);
    });

    it('reports an empty address or password immediately', 0, () => {
      expect(validateAddress('')).assertEqual(AddressIssue.Empty);
      expect(validateAddress('   ')).assertEqual(AddressIssue.Empty);
      expect(validatePassword('')).assertEqual(PasswordIssue.Empty);
      expect(validatePassword('   ')).assertEqual(PasswordIssue.Empty);
    });

    it('rejects malformed addresses', 0, () => {
      expect(validateAddress('not-an-ip')).assertEqual(AddressIssue.InvalidIpv4);
      expect(validateAddress('999.1.1.1')).assertEqual(AddressIssue.InvalidIpv4);
      expect(validateAddress('192.168.1')).assertEqual(AddressIssue.InvalidIpv4);
    });

    it('explains how to fix common paste mistakes', 0, () => {
      expect(validateAddress('http://192.168.1.50')).assertEqual(AddressIssue.HasScheme);
      expect(validateAddress('https://192.168.1.50')).assertEqual(AddressIssue.HasScheme);
      expect(validateAddress('192.168.1.50:4096')).assertEqual(AddressIssue.ContainsPort);
      expect(validateAddress('::1')).assertEqual(AddressIssue.Ipv6Unsupported);
      expect(validateAddress('[fe80::1]')).assertEqual(AddressIssue.Ipv6Unsupported);
      expect(validateAddress('fe80::1')).assertEqual(AddressIssue.Ipv6Unsupported);
    });

    it('validates the port field', 0, () => {
      expect(validatePortText('')).assertEqual(PortIssue.Empty);
      expect(validatePortText('   ')).assertEqual(PortIssue.Empty);
      expect(validatePortText('abc')).assertEqual(PortIssue.NotANumber);
      expect(validatePortText('40.96')).assertEqual(PortIssue.NotANumber);
      expect(validatePortText('-1')).assertEqual(PortIssue.NotANumber);
      expect(validatePortText('0')).assertEqual(PortIssue.OutOfRange);
      expect(validatePortText('65536')).assertEqual(PortIssue.OutOfRange);
      expect(validatePortText('99999999999999999999')).assertEqual(PortIssue.OutOfRange);
    });

    it('aggregates field issues for the page', 0, () => {
      const valid: ServerConfigValidation = validateServerConfig({
        address: '192.168.1.50',
        portText: '4096',
        password: 'secret'
      });
      expect(valid.addressIssue).assertEqual(AddressIssue.None);
      expect(valid.portIssue).assertEqual(PortIssue.None);
      expect(valid.passwordIssue).assertEqual(PasswordIssue.None);

      const invalid: ServerConfigValidation = validateServerConfig({
        address: '999.1.1.1',
        portText: '0',
        password: ''
      });
      expect(invalid.addressIssue).assertEqual(AddressIssue.InvalidIpv4);
      expect(invalid.portIssue).assertEqual(PortIssue.OutOfRange);
      expect(invalid.passwordIssue).assertEqual(PasswordIssue.Empty);
    });
  });
}
