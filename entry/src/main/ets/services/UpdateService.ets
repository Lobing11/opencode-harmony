export const UPDATE_URL: string = 'https://api.github.com/repos/Lobing11/opencode-harmony/releases/latest';
export const UPDATE_RELEASES_PAGE: string = 'https://github.com/Lobing11/opencode-harmony/releases/latest';
export const UPDATE_TIMEOUT_MS: number = 8000;

export const UPDATE_STATE_IDLE: string = 'idle';
export const UPDATE_STATE_CHECKING: string = 'checking';
export const UPDATE_STATE_UP_TO_DATE: string = 'up-to-date';
export const UPDATE_STATE_AVAILABLE: string = 'update-available';
export const UPDATE_STATE_ERROR: string = 'error';

export const UPDATE_COMPARE_UP_TO_DATE: string = 'up-to-date';
export const UPDATE_COMPARE_AVAILABLE: string = 'update-available';

export const UPDATE_ERROR_NETWORK: string = 'network';
export const UPDATE_ERROR_TIMEOUT: string = 'timeout';
export const UPDATE_ERROR_RATE_LIMITED: string = 'rateLimited';
export const UPDATE_ERROR_SERVER: string = 'server';
export const UPDATE_ERROR_NOT_FOUND: string = 'notFound';
export const UPDATE_ERROR_INVALID_RESPONSE: string = 'invalidResponse';
export const UPDATE_ERROR_UNKNOWN: string = 'unknown';

export interface UpdateRequest {
  url: string;
  headers: Record<string, string>;
  timeoutMs: number;
}

export interface UpdateHttpResult {
  status: number;
  body: string;
}

export interface UpdateRelease {
  tagName: string;
  name: string;
  htmlUrl: string;
  publishedAt: string;
  body: string;
}

export interface UpdateCache {
  checkedAt: number;
  tagName: string;
  name: string;
  htmlUrl: string;
  publishedAt: string;
  body: string;
  compareResult: string;
}

export interface UpdateCheckResult {
  state: string;
  errorKind: string;
  cache: UpdateCache | undefined;
  previousCache: UpdateCache | undefined;
  checkedAt: number;
}

export interface SemVer {
  major: number;
  minor: number;
  patch: number;
}

export class UpdateRequestError extends Error {
  readonly kind: string;

  constructor(kind: string, message: string) {
    super(message);
    this.name = 'UpdateRequestError';
    this.kind = kind;
  }
}

/** HTTP abstraction so UpdateService can be host-tested with a fake client. */
export interface UpdateClient {
  get(request: UpdateRequest): Promise<UpdateHttpResult>;
}

export interface UpdateCacheStore {
  read(): Promise<UpdateCache | undefined>;
  write(cache: UpdateCache): Promise<void>;
}

interface RawRelease {
  tag_name?: string;
  name?: string;
  body?: string;
  html_url?: string;
  published_at?: string;
}

function digitsOnly(text: string): boolean {
  if (text.length === 0) {
    return false;
  }
  let index: number = 0;
  while (index < text.length) {
    const code: number = text.charCodeAt(index);
    if (code < 48 || code > 57) {
      return false;
    }
    index += 1;
  }
  return true;
}

/** Parses "1.2.3", "v1.2.3", "V1.2.3-beta.1" (suffix after - or + ignored); undefined if invalid. */
export function parseSemver(text: string): SemVer | undefined {
  let value: string = text.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  let cut: number = value.length;
  const dash: number = value.indexOf('-');
  if (dash >= 0 && dash < cut) {
    cut = dash;
  }
  const plus: number = value.indexOf('+');
  if (plus >= 0 && plus < cut) {
    cut = plus;
  }
  value = value.substring(0, cut);
  const parts: string[] = value.split('.');
  if (parts.length !== 3) {
    return undefined;
  }
  let index: number = 0;
  while (index < 3) {
    if (!digitsOnly(parts[index])) {
      return undefined;
    }
    index += 1;
  }
  const major: number = Number.parseInt(parts[0], 10);
  const minor: number = Number.parseInt(parts[1], 10);
  const patch: number = Number.parseInt(parts[2], 10);
  if (major !== major || minor !== minor || patch !== patch) {
    return undefined;
  }
  return { major: major, minor: minor, patch: patch };
}

export function compareSemver(a: SemVer, b: SemVer): number {
  if (a.major !== b.major) {
    return a.major > b.major ? 1 : -1;
  }
  if (a.minor !== b.minor) {
    return a.minor > b.minor ? 1 : -1;
  }
  if (a.patch !== b.patch) {
    return a.patch > b.patch ? 1 : -1;
  }
  return 0;
}

/** Returns 'update-available' | 'up-to-date' | 'invalid'. Remote older than current counts as up-to-date. */
export function compareReleaseTag(tagName: string, currentVersion: string): string {
  const remote: SemVer | undefined = parseSemver(tagName);
  const current: SemVer | undefined = parseSemver(currentVersion);
  if (remote === undefined || current === undefined) {
    return 'invalid';
  }
  return compareSemver(remote, current) > 0 ? UPDATE_COMPARE_AVAILABLE : UPDATE_COMPARE_UP_TO_DATE;
}

/** Builds the GitHub Releases request; never carries any token or Authorization header. */
export function buildUpdateRequest(versionName: string): UpdateRequest {
  const headers: Record<string, string> = {
    'User-Agent': 'OpenCodeHarmony/' + versionName,
    'Accept': 'application/vnd.github+json'
  };
  const request: UpdateRequest = { url: UPDATE_URL, headers: headers, timeoutMs: UPDATE_TIMEOUT_MS };
  return request;
}

export function parseRelease(bodyText: string): UpdateRelease | undefined {
  let raw: RawRelease;
  try {
    raw = JSON.parse(bodyText) as RawRelease;
  } catch (error) {
    return undefined;
  }
  if (raw === null || raw === undefined) {
    return undefined;
  }
  if (typeof raw.tag_name !== 'string' || raw.tag_name.length === 0) {
    return undefined;
  }
  if (typeof raw.html_url !== 'string' || raw.html_url.length === 0) {
    return undefined;
  }
  if (parseSemver(raw.tag_name) === undefined) {
    return undefined;
  }
  const release: UpdateRelease = {
    tagName: raw.tag_name,
    name: typeof raw.name === 'string' ? raw.name : '',
    htmlUrl: raw.html_url,
    publishedAt: typeof raw.published_at === 'string' ? raw.published_at : '',
    body: typeof raw.body === 'string' ? raw.body : ''
  };
  return release;
}

/** Returns '' for 200, otherwise the PRD §9.5 category. */
export function classifyHttpStatus(status: number): string {
  if (status === 200) {
    return '';
  }
  if (status === 403 || status === 429) {
    return UPDATE_ERROR_RATE_LIMITED;
  }
  if (status === 404) {
    return UPDATE_ERROR_NOT_FOUND;
  }
  return UPDATE_ERROR_SERVER;
}

export function classifyFetchError(error: Object): string {
  if (error instanceof UpdateRequestError) {
    const failure: UpdateRequestError = error as UpdateRequestError;
    if (failure.kind === UPDATE_ERROR_TIMEOUT || failure.kind === UPDATE_ERROR_NETWORK) {
      return failure.kind;
    }
    return UPDATE_ERROR_UNKNOWN;
  }
  return UPDATE_ERROR_UNKNOWN;
}

export class UpdateService {
  private readonly client: UpdateClient;
  private readonly cacheStore: UpdateCacheStore;
  private readonly nowFn: () => number;

  constructor(client: UpdateClient, cacheStore: UpdateCacheStore, nowFn?: () => number) {
    this.client = client;
    this.cacheStore = cacheStore;
    this.nowFn = nowFn === undefined ? (): number => Date.now() : nowFn;
  }

  /** Reads the cached check result; never triggers a network request. */
  async loadCache(): Promise<UpdateCache | undefined> {
    try {
      const cache: UpdateCache | undefined = await this.cacheStore.read();
      if (cache === undefined) {
        return undefined;
      }
      if (cache.compareResult !== UPDATE_COMPARE_UP_TO_DATE && cache.compareResult !== UPDATE_COMPARE_AVAILABLE) {
        return undefined;
      }
      return cache;
    } catch (error) {
      return undefined;
    }
  }

  async check(versionName: string): Promise<UpdateCheckResult> {
    const previous: UpdateCache | undefined = await this.loadCache();
    const nowMs: number = this.nowFn();
    try {
      const response: UpdateHttpResult = await this.client.get(buildUpdateRequest(versionName));
      const statusError: string = classifyHttpStatus(response.status);
      if (statusError.length > 0) {
        return this.errorResult(statusError, previous, nowMs);
      }
      const release: UpdateRelease | undefined = parseRelease(response.body);
      if (release === undefined) {
        return this.errorResult(UPDATE_ERROR_INVALID_RESPONSE, previous, nowMs);
      }
      const compareResult: string = compareReleaseTag(release.tagName, versionName);
      if (compareResult === 'invalid') {
        return this.errorResult(UPDATE_ERROR_INVALID_RESPONSE, previous, nowMs);
      }
      const cache: UpdateCache = {
        checkedAt: nowMs,
        tagName: release.tagName,
        name: release.name,
        htmlUrl: release.htmlUrl,
        publishedAt: release.publishedAt,
        body: release.body,
        compareResult: compareResult
      };
      try {
        await this.cacheStore.write(cache);
      } catch (error) {
        // a cache write failure must not hide a successful check result
      }
      const state: string = compareResult === UPDATE_COMPARE_AVAILABLE
        ? UPDATE_STATE_AVAILABLE : UPDATE_STATE_UP_TO_DATE;
      const result: UpdateCheckResult = {
        state: state,
        errorKind: '',
        cache: cache,
        previousCache: previous,
        checkedAt: nowMs
      };
      return result;
    } catch (error) {
      return this.errorResult(classifyFetchError(error as Object), previous, nowMs);
    }
  }

  private errorResult(errorKind: string, previous: UpdateCache | undefined, nowMs: number): UpdateCheckResult {
    const result: UpdateCheckResult = {
      state: UPDATE_STATE_ERROR,
      errorKind: errorKind,
      cache: undefined,
      previousCache: previous,
      checkedAt: nowMs
    };
    return result;
  }
}
