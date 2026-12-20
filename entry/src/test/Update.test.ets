import { describe, it, expect } from '@ohos/hypium';
import {
  buildUpdateRequest,
  classifyFetchError,
  classifyHttpStatus,
  compareReleaseTag,
  compareSemver,
  parseRelease,
  parseSemver,
  SemVer,
  UPDATE_COMPARE_AVAILABLE,
  UPDATE_COMPARE_UP_TO_DATE,
  UPDATE_ERROR_INVALID_RESPONSE,
  UPDATE_ERROR_NETWORK,
  UPDATE_ERROR_NOT_FOUND,
  UPDATE_ERROR_RATE_LIMITED,
  UPDATE_ERROR_SERVER,
  UPDATE_ERROR_TIMEOUT,
  UPDATE_ERROR_UNKNOWN,
  UPDATE_STATE_AVAILABLE,
  UPDATE_STATE_ERROR,
  UPDATE_STATE_UP_TO_DATE,
  UPDATE_TIMEOUT_MS,
  UPDATE_URL,
  UpdateCache,
  UpdateCacheStore,
  UpdateCheckResult,
  UpdateClient,
  UpdateHttpResult,
  UpdateRequest,
  UpdateRequestError,
  UpdateRelease,
  UpdateService
} from '../main/ets/services/UpdateService';

const VALID_RELEASE_JSON: string = '{"tag_name":"v1.1.0","name":"V1.1","html_url":"https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0","published_at":"2026-12-20T08:00:00Z","body":"- 传输中心 - 关于页"}';

function fakeReleaseJson(tagName: string, htmlUrl: string): string {
  return '{"tag_name":"' + tagName + '","name":"Rel","html_url":"' + htmlUrl
    + '","published_at":"2026-12-20T08:00:00Z","body":"notes"}';
}

class FakeCacheStore implements UpdateCacheStore {
  cache: UpdateCache | undefined = undefined;
  writes: number = 0;
  failWrite: boolean = false;

  async read(): Promise<UpdateCache | undefined> {
    return this.cache;
  }

  async write(cache: UpdateCache): Promise<void> {
    if (this.failWrite) {
      throw new Error('cache write failed');
    }
    this.cache = cache;
    this.writes += 1;
  }
}

class FakeUpdateClient implements UpdateClient {
  requests: UpdateRequest[] = [];
  status: number = 200;
  body: string = '';
  failure: UpdateRequestError | undefined = undefined;

  async get(request: UpdateRequest): Promise<UpdateHttpResult> {
    this.requests.push(request);
    if (this.failure !== undefined) {
      throw this.failure;
    }
    const result: UpdateHttpResult = { status: this.status, body: this.body };
    return result;
  }
}

function makeCache(tagName: string, compareResult: string, checkedAt: number): UpdateCache {
  const cache: UpdateCache = {
    checkedAt: checkedAt,
    tagName: tagName,
    name: 'Old',
    htmlUrl: 'https://github.com/Lobing11/opencode-harmony/releases/tag/' + tagName,
    publishedAt: '2026-12-19T08:00:00Z',
    body: 'old notes',
    compareResult: compareResult
  };
  return cache;
}

export default function updateTest() {
  describe('updateSemver', () => {
    it('parsesSemverWithPrefixAndSuffix', 0, () => {
      const plain: SemVer | undefined = parseSemver('1.2.3');
      expect(plain !== undefined).assertTrue();
      if (plain !== undefined) {
        expect(plain.major).assertEqual(1);
        expect(plain.minor).assertEqual(2);
        expect(plain.patch).assertEqual(3);
      }
      const prefixed: SemVer | undefined = parseSemver('v2.0.0');
      expect(prefixed !== undefined && prefixed.major === 2).assertTrue();
      const prerelease: SemVer | undefined = parseSemver('V1.1.0-beta.1');
      expect(prerelease !== undefined && prerelease.minor === 1 && prerelease.patch === 0).assertTrue();
      const build: SemVer | undefined = parseSemver('1.1.0+build.7');
      expect(build !== undefined && build.patch === 0).assertTrue();
      expect(parseSemver('1.2')).assertUndefined();
      expect(parseSemver('abc')).assertUndefined();
      expect(parseSemver('1.x.3')).assertUndefined();
      expect(parseSemver('')).assertUndefined();
    });

    it('comparesSemverSegments', 0, () => {
      const a: SemVer = { major: 1, minor: 1, patch: 0 };
      const b: SemVer = { major: 1, minor: 0, patch: 9 };
      const c: SemVer = { major: 1, minor: 0, patch: 10 };
      expect(compareSemver(a, b)).assertEqual(1);
      expect(compareSemver(c, b)).assertEqual(1);
      expect(compareSemver(a, a)).assertEqual(0);
      expect(compareSemver(b, c)).assertEqual(-1);
    });

    it('comparesReleaseTagsAgainstCurrentVersion', 0, () => {
      expect(compareReleaseTag('v1.1.0', '1.0.0')).assertEqual(UPDATE_COMPARE_AVAILABLE);
      expect(compareReleaseTag('1.2.0', '1.1.9')).assertEqual(UPDATE_COMPARE_AVAILABLE);
      expect(compareReleaseTag('1.0.0', '1.0.0')).assertEqual(UPDATE_COMPARE_UP_TO_DATE);
      expect(compareReleaseTag('V1.0.0-beta.1', '1.0.0')).assertEqual(UPDATE_COMPARE_UP_TO_DATE);
      expect(compareReleaseTag('v0.9.9', '1.0.0')).assertEqual(UPDATE_COMPARE_UP_TO_DATE);
      expect(compareReleaseTag('v1.2', '1.0.0')).assertEqual('invalid');
      expect(compareReleaseTag('v1.1.0', 'bad-version')).assertEqual('invalid');
    });
  });

  describe('updateResponseAndErrors', () => {
    it('parsesReleasePayload', 0, () => {
      const release: UpdateRelease | undefined = parseRelease(VALID_RELEASE_JSON);
      expect(release !== undefined).assertTrue();
      if (release !== undefined) {
        expect(release.tagName).assertEqual('v1.1.0');
        expect(release.name).assertEqual('V1.1');
        expect(release.htmlUrl).assertEqual('https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0');
        expect(release.publishedAt).assertEqual('2026-12-20T08:00:00Z');
        expect(release.body.indexOf('传输中心') >= 0).assertTrue();
      }
      expect(parseRelease('not json')).assertUndefined();
      expect(parseRelease('{"tag_name":"v1.1.0"}')).assertUndefined();
      expect(parseRelease('{"tag_name":"bad","html_url":"https://x"}')).assertUndefined();
      expect(parseRelease('{"html_url":"https://x"}')).assertUndefined();
      expect(parseRelease('{}')).assertUndefined();
    });

    it('classifiesHttpStatusesAndFetchErrors', 0, () => {
      expect(classifyHttpStatus(200)).assertEqual('');
      expect(classifyHttpStatus(403)).assertEqual(UPDATE_ERROR_RATE_LIMITED);
      expect(classifyHttpStatus(429)).assertEqual(UPDATE_ERROR_RATE_LIMITED);
      expect(classifyHttpStatus(404)).assertEqual(UPDATE_ERROR_NOT_FOUND);
      expect(classifyHttpStatus(500)).assertEqual(UPDATE_ERROR_SERVER);
      expect(classifyHttpStatus(502)).assertEqual(UPDATE_ERROR_SERVER);
      expect(classifyHttpStatus(301)).assertEqual(UPDATE_ERROR_SERVER);
      expect(classifyFetchError(new UpdateRequestError(UPDATE_ERROR_TIMEOUT, 't'))).assertEqual(UPDATE_ERROR_TIMEOUT);
      expect(classifyFetchError(new UpdateRequestError(UPDATE_ERROR_NETWORK, 'n'))).assertEqual(UPDATE_ERROR_NETWORK);
      expect(classifyFetchError(new UpdateRequestError('other', 'o'))).assertEqual(UPDATE_ERROR_UNKNOWN);
      expect(classifyFetchError(new Error('plain'))).assertEqual(UPDATE_ERROR_UNKNOWN);
    });

    it('buildsRequestWithoutAnyCredentials', 0, () => {
      const request: UpdateRequest = buildUpdateRequest('1.1.0');
      expect(request.url).assertEqual(UPDATE_URL);
      expect(request.url).assertEqual('https://api.github.com/repos/Lobing11/opencode-harmony/releases/latest');
      expect(request.timeoutMs).assertEqual(UPDATE_TIMEOUT_MS);
      expect(request.timeoutMs).assertEqual(8000);
      expect(request.headers['User-Agent']).assertEqual('OpenCodeHarmony/1.1.0');
      expect(request.headers['Accept']).assertEqual('application/vnd.github+json');
      expect(request.headers['Authorization']).assertUndefined();
    });
  });

  describe('updateService', () => {
    it('reportsUpdateAvailableAndWritesCache', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      client.body = VALID_RELEASE_JSON;
      const store: FakeCacheStore = new FakeCacheStore();
      const service: UpdateService = new UpdateService(client, store, (): number => 1700000000000);
      const result: UpdateCheckResult = await service.check('1.0.0');
      expect(result.state).assertEqual(UPDATE_STATE_AVAILABLE);
      expect(result.errorKind).assertEqual('');
      expect(result.previousCache).assertUndefined();
      expect(client.requests.length).assertEqual(1);
      expect(client.requests[0].url).assertEqual(UPDATE_URL);
      expect(client.requests[0].headers['User-Agent']).assertEqual('OpenCodeHarmony/1.0.0');
      expect(store.writes).assertEqual(1);
      expect(store.cache !== undefined).assertTrue();
      if (store.cache !== undefined) {
        expect(store.cache.checkedAt).assertEqual(1700000000000);
        expect(store.cache.tagName).assertEqual('v1.1.0');
        expect(store.cache.compareResult).assertEqual(UPDATE_COMPARE_AVAILABLE);
        expect(store.cache.htmlUrl).assertEqual('https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0');
      }
      expect(result.cache !== undefined && result.cache.compareResult === UPDATE_COMPARE_AVAILABLE).assertTrue();
    });

    it('reportsUpToDateForEqualOrOlderRelease', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      const store: FakeCacheStore = new FakeCacheStore();
      const service: UpdateService = new UpdateService(client, store, (): number => 500);
      client.body = fakeReleaseJson('v1.0.0', 'https://example.com/rel');
      const equalResult: UpdateCheckResult = await service.check('1.0.0');
      expect(equalResult.state).assertEqual(UPDATE_STATE_UP_TO_DATE);
      expect(store.cache !== undefined && store.cache.compareResult === UPDATE_COMPARE_UP_TO_DATE).assertTrue();
      client.body = fakeReleaseJson('v0.9.0', 'https://example.com/rel');
      const olderResult: UpdateCheckResult = await service.check('1.0.0');
      expect(olderResult.state).assertEqual(UPDATE_STATE_UP_TO_DATE);
      expect(store.writes).assertEqual(2);
    });

    it('keepsPreviousCacheOnHttpErrors', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      const store: FakeCacheStore = new FakeCacheStore();
      const previous: UpdateCache = makeCache('v1.0.0', UPDATE_COMPARE_UP_TO_DATE, 111);
      store.cache = previous;
      const service: UpdateService = new UpdateService(client, store, (): number => 999);
      client.status = 403;
      client.body = '{"message":"rate limit"}';
      const limited: UpdateCheckResult = await service.check('1.0.0');
      expect(limited.state).assertEqual(UPDATE_STATE_ERROR);
      expect(limited.errorKind).assertEqual(UPDATE_ERROR_RATE_LIMITED);
      expect(limited.cache).assertUndefined();
      expect(limited.previousCache !== undefined && limited.previousCache.tagName === 'v1.0.0').assertTrue();
      expect(store.writes).assertEqual(0);
      expect(store.cache !== undefined && store.cache.checkedAt === 111).assertTrue();
      client.status = 429;
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_RATE_LIMITED);
      client.status = 404;
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_NOT_FOUND);
      client.status = 500;
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_SERVER);
      expect(store.writes).assertEqual(0);
    });

    it('mapsTimeoutNetworkAndInvalidPayloadErrors', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      const store: FakeCacheStore = new FakeCacheStore();
      const service: UpdateService = new UpdateService(client, store, (): number => 1);
      client.failure = new UpdateRequestError(UPDATE_ERROR_TIMEOUT, 'timeout');
      const timeoutResult: UpdateCheckResult = await service.check('1.0.0');
      expect(timeoutResult.state).assertEqual(UPDATE_STATE_ERROR);
      expect(timeoutResult.errorKind).assertEqual(UPDATE_ERROR_TIMEOUT);
      client.failure = new UpdateRequestError(UPDATE_ERROR_NETWORK, 'offline');
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_NETWORK);
      client.failure = undefined;
      client.status = 200;
      client.body = 'not-json';
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_INVALID_RESPONSE);
      client.body = '{"tag_name":"nightly","html_url":"https://x"}';
      expect((await service.check('1.0.0')).errorKind).assertEqual(UPDATE_ERROR_INVALID_RESPONSE);
      expect(store.writes).assertEqual(0);
      expect(store.cache).assertUndefined();
    });

    it('returnsSuccessEvenWhenCacheWriteFails', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      client.body = VALID_RELEASE_JSON;
      const store: FakeCacheStore = new FakeCacheStore();
      store.failWrite = true;
      const service: UpdateService = new UpdateService(client, store, (): number => 10);
      const result: UpdateCheckResult = await service.check('1.0.0');
      expect(result.state).assertEqual(UPDATE_STATE_AVAILABLE);
    });

    it('loadsCacheWithoutNetworkAndRejectsUnknownCompareResult', 0, async () => {
      const client: FakeUpdateClient = new FakeUpdateClient();
      const store: FakeCacheStore = new FakeCacheStore();
      const service: UpdateService = new UpdateService(client, store, (): number => 10);
      store.cache = makeCache('v1.1.0', UPDATE_COMPARE_AVAILABLE, 777);
      const loaded: UpdateCache | undefined = await service.loadCache();
      expect(loaded !== undefined && loaded.checkedAt === 777).assertTrue();
      expect(client.requests.length).assertEqual(0);
      store.cache = makeCache('v1.1.0', 'weird', 778);
      expect(await service.loadCache()).assertUndefined();
      expect(client.requests.length).assertEqual(0);
    });
  });
}
