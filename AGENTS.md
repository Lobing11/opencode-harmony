# OpenCode Harmony — AGENTS.md

## Project
A native OpenCode client for HarmonyOS 7.0 (API 26), written in ArkTS/ArkUI.
The phone is a client only: OpenCode Server runs on a PC and is reached over the local network.

- Repo: https://github.com/Lobing11/opencode-harmony (public)
- Project name: `OpenCodeHarmony` (directory); repo name `opencode-harmony`
- Bundle name: `com.lobing.opencodeharmony`
- Template: Empty Ability, Stage model, Application
- Version: `1.0.0` / `versionCode 1000000` — see `docs/CONVENTIONS.md` before changing it

## Environment (verified on the development machine)
- DevEco Studio 26.0.0.851 — `D:\DevEco Studio`
- HarmonyOS SDK: API 26, platform 26.0.0 — `D:\DevEco Studio\sdk\default`
- `hdc` 3.2.0f — `D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`
- Build: **no hvigor wrapper is committed**. Use `D:\DevEco Studio\tools\hvigor\bin\hvigorw.bat`
  (or `scripts\build.ps1`), which runs on DevEco's bundled Node at `D:\DevEco Studio\tools\node`.
  A bare `hvigorw` bootstraps into `%USERPROFILE%\.hvigor` and needs npm access; do not use it.
- Host: Windows 11 x64; the PC's LAN address is not stable
- Linux test server: Kylin V10 SP1 desktop (2503), aarch64, OpenCode 2.6.4 installed globally via nvm
  (`~/.nvm/versions/node/v20.20.2/bin/opencode`); an existing shared service listens on `127.0.0.1:49374`.
  Non-interactive SSH needs the absolute binary path or `source ~/.nvm/nvm.sh`; M2 details in `docs/LINUX_COMPAT.md`

`compileSdkVersion`, `targetSdkVersion` and `compatibleSdkVersion` must all be `26.0.0`.
HarmonyOS 7.0 ships API 26 — do not copy SDK values from 5.x/6.x tutorials.

## Server contract (OpenCode 2.x, verified against 2.6.4)
- `opencode serve --hostname 0.0.0.0 --port 4096`; the default port is 4096.
- Auth is HTTP Basic. The username is always `opencode`; the password comes from `OPENCODE_PASSWORD`.
- Every route lives under `/api`, and that surface is marked experimental.
  `GET /openapi.json` serves the OpenAPI 3.1 spec — treat it as the source of truth, not this file.
  In 2.6.4 `GET /doc` returns the web UI HTML, not the spec. `GET /api/session` returns a
  paginated `{ data, cursor }` object.
- Core routes: `GET /api/info`, `GET /api/project`, `GET /api/session`,
  `POST /api/session/{id}/prompt`, `GET /api/event` (SSE).
- `prompt` returns as soon as the message is queued (`{ data: Session.Inbox.User }`). The answer arrives on `/api/event`.
- `GET /api/event` (2.6.4, verified on device): frames are `data: <json V2Event>` separated by blank lines,
  plus `: heartbeat` comments; the event name is the JSON `type` (no SSE `event:` line). The `types` query does
  not accept comma lists; events are server-wide, filter by `data.sessionID`.
  Text: `session.text.started/delta/ended` (`data.assistantMessageID`, `ordinal`, `delta`/`text`);
  completion: `session.execution.succeeded/failed/interrupted` (`failed` carries `data.error.message`).
  `session.text.ended` ends one text part, not the execution. Persisted messages appear in
  `GET /api/session/{id}/message` (`order=desc` is newest first; reverse for display); refresh after execution ends.

## Platform gotchas (verified against SDK 26)
- HTTP uses `@ohos.net.http`; the app needs `ohos.permission.INTERNET`.
- ArkWeb spike (verified on device, API 26): `Web({ src: $rawfile('.../index.html') })` loads local
  relative CSS/JS under `resource:/RAWFILE/...`; `javaScriptAccess(true)` plus the attribute form of
  `javaScriptProxy` lets JS call ArkTS methods; `controller.runJavaScript()` returns `Promise<string>`
  (result is a JSON-quoted string, e.g. `"hello"`) after `onPageEnd`; JS
  `document.documentElement.scrollHeight` equals ArkTS vp and can drive component height through a
  proxy callback. `fileAccess(false)` and `domStorageAccess(false)` are sufficient for local content.
- SSE uses `HttpRequest.requestInStream()` plus `on('dataReceive')`, `readTimeout: 0` (no timeout per API 26 docs).
  Chunks arrive as `ArrayBuffer`s that do not line up with SSE frames: keep a buffer,
  split on the event delimiter, and decode UTF-8 incrementally with
  `util.TextDecoder.decodeToString(bytes, { stream: true/false })` (`decodeWithStream` is deprecated since API 12).
- Cleartext HTTP is **allowed by default** for `@ohos.net.http` on this device. Measured on
  HarmonyOS 7.0 / API 26: an unauthenticated `GET http://<PC-IP>:4096/api/info` returned 401
  with no network config at all. The config below is committed so the policy is explicit
  rather than implicit, not because the request would otherwise fail.
- Wiring (verified end to end): `entry/src/main/resources/base/profile/network_config.json`
  plus `module.json5` → `metadata: { name: "ohos.net.network_security_config",
  resource: "$profile:network_config" }`. Setting `base-config.cleartextTrafficPermitted`
  to `false` makes the same request fail with `2300997 "Cleartext traffic not permitted"`;
  setting it back to `true` restores it. The name and the resource binding are therefore known-good.
- The allow is global (`base-config`) on purpose: the PC address is a user setting and cannot
  be known at build time, so a `domain-config` allowlist is impossible. Revisit only if the
  app ever talks to a fixed set of hosts.
- ArkWeb keeps its own cleartext policy and is **not** covered by `base-config`: measured on
  HarmonyOS 7.0 / API 26 with `base-config.cleartextTrafficPermitted: false`, native `@ohos.net.http`
  fails with `2300997` while `fetch`/`Image` from a rawfile `Web` page to `http://<PC-IP>:4096`
  still succeed. A `component-config` entry `{ "name": "ArkWeb", "cleartextTrafficPermitted": false }`
  had no effect in this test (format/behavior not confirmed) — do not rely on it. Local `$rawfile`
  HTML/CSS/JS loads with no network config. Markdown rendering (`components/MarkdownView.ets` +
  `resources/rawfile/markdown/`, markdown-it 14.1.0 MIT, `html:false`) uses a CSP of
  `default-src 'none'` with local script/style and `img-src data:` so remote resources are blocked;
  JS reports `scrollHeight` (vp) through `javaScriptProxy` and ArkTS sets the Web height.
- Credentials go in `@ohos.security.asset` (Asset Store Kit). `preferences` is not secure storage.
- File pickers (verified on device API 26, nova 14 Ultra, `docs/POC_V1.1.md`):
  `DocumentViewPicker(context).select()` returns `file://docs/storage/Users/currentUser/...` (percent-encoded)
  with a temporary read-only grant: still readable after background→foreground in the same process, but
  `aa force-stop` + cold start fails with `13900001 Operation not permitted`. `PhotoViewPicker().select()` returns
  `file://media/Photo/...` which stayed readable after restart on this device. Neither needs a storage permission.
  Never persist a picker URI as a durable source: stream the picked file into the sandbox immediately (1 MiB
  `readSync`/`writeSync` chunks with `{ length }`, hash with `cryptoFramework.createMd('SHA256')`; PSS via
  `hidebug.getPss()` in KB; yield to the UI loop between chunks).
- Share Kit target app (verified API 26, `docs/POC_V1.1.md`): `EntryAbility` registers a second skill
  `actions: ["ohos.want.action.sendData"]` whose `uris` use `scheme: "file"`, `utd`, and `maxFileSupported`.
  Declaring `general.object` is required for Files app shares of arbitrary files (e.g. `.bin`); `general.file`
  plus `general.image` alone was not shown for `.bin` shares. Handle the Want in `onCreate`/`onNewWant`:
  `systemShare.getSharedData(want)` (Share Kit) returns records with `utd`/`uri`/`title`/`content`; copy each
  `uri` into the sandbox immediately and verify SHA-256. Save to user files: `DocumentViewPicker(context).save(
  { newFileNames })` returns `file://docs/...` URIs; open `READ_WRITE | TRUNC`, stream chunks, then hash the URI
  back. No extra storage/album permission needed for either flow.
- Network PoC (verified API 26, `docs/POC_V1.1.md`): `http.createHttp().requestInStream()` delivers
  `ArrayBuffer` chunks via `on('dataReceive')`; `destroy()` cancels and the awaited promise rejects with `2300023`
  (treat as intentional cancel). Default TLS rejects a self-signed server with `2300060`, but
  `HttpRequestOptions.caPath` pointing at a sandbox PEM (self-signed cert with `CA:TRUE` and SAN IP/DNS) succeeds;
  `caData`, `certificatePinning` (publicKeyHash + SHA-256) and `remoteValidation` also exist. `webSocket` works on
  `ws://` (close code 1000); `WebSocketRequestOptions.caPath` exists for `wss://` (not separately tested yet).
  For local tests `hdc rport tcp:4210 tcp:4210` maps device loopback to the host; `scripts/poc/v1105-server.mjs` is
  a zero-dependency Node harness (HTTP/HTTPS/WebSocket).

## Architecture
- UI: `pages/`, `components/`; entry `pages/HomePage` hosts a single `Navigation` stack
  (`ProjectListPage` → `SessionListPage` → `NewSessionPage`; `ServerConfigPage` is a destination)
- Application: `services/`, `store/`
- API: `network/` (HTTP client, Basic auth)
- Event: `network/` (SSE parser, incremental)
- Storage: `storage/` (preferences for non-secrets, asset for credentials)

## Technology
ArkTS, ArkUI, `@ohos.net.http`, Server-Sent Events, `@ohos.security.asset`

## Development Rules
1. Use ArkTS-compatible syntax: no `any`/`unknown`, no dynamic property access, no Node built-ins.
2. Keep UI and business logic separated.
3. Do not put HTTP requests directly in UI pages.
4. All API calls must go through `OpenCodeClient`.
5. All server credentials must use secure storage.
6. Never log passwords or authorization headers.
7. Handle network errors explicitly: timeout, 401, connection refused, stream drop.
8. Use typed interfaces for API responses; derive them from `/openapi.json`.
9. Do not introduce dependencies without justification.
10. Keep changes small and testable.
11. Never hardcode the PC address or the server password; both are user settings.

## Workflow
0. Before any V1.1+ work, read `docs/ROADMAP.md` (§0 decisions, §4 task board, §8 resume workflow, §9 progress log) and resume the first `[~]` task, otherwise the next unchecked `[ ]` task in the current version. Update the task board and progress log after each verified slice; progress is intermittent, so never rely on dates.
1. Inspect existing files before editing.
2. Explain the implementation plan.
3. Modify only relevant files.
4. Run available checks.
5. Report modified files and test results.
6. Never claim a test passed without running it.

## Build & run
```
powershell -ExecutionPolicy Bypass -File scripts\build.ps1        # -> entry\build\...\entry-default-signed.hap
& "D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" install -r entry\build\default\outputs\default\entry-default-signed.hap
```
- `hdc` is not on PATH; always call it by its full SDK path.
- Signing material is **not in the repo**. `build-profile.json5` is committed without
  `signingConfigs`; the local copy lives in `signing\build-profile.local.json5` (gitignored).
  `scripts\signing.ps1 -Action on|off|capture|status` switches between the two.
  Never commit that block, a `.p12`/`.p7b`/`.cer`, or a password.

## Docs
- `README.md` — what it is and how to run it
- `docs/WORKFLOW.md` — milestones M0–M5, daily loop, release checklist, risks
- `docs/ROADMAP.md` — next phase (V1.1 → V2.0) roadmap, frozen V1.1 task board, PoC list and resume workflow; read before V1.1+ work
- `docs/CONVENTIONS.md` — names, version formula, branches, commit format
- `docs/PRD_V1.1.md` — frozen V1.1 product requirements and interaction flows
- `docs/POC_V1.1.md` — Sprint 1 HarmonyOS PoC records (sources, on-device measurements, conclusions)
- `docs/BRIDGE_PROTOCOL.md` — Bridge protocol v0.1 (pairing/auth, file API, chunked transfer, error codes, versioning)
- `bridge/` — PC Bridge companion service (Node.js + TypeScript, zero runtime dependencies, D8; Node >= 24 runs `.ts` directly; HTTPS by default via openssl-generated self-signed cert in `bridge/data/certs` (`--cert/--key` to override; SAN = 127.0.0.1 + LAN IPv4s + localhost + hostname); pairing endpoints `/api/v1/pairing/start` (loopback only) & `/verify`, `/api/v1/pairing/cert`, Bearer-token gate; vendored MIT `qrcode-generator` for terminal QR; fs/transfers endpoints implemented in `bridge/src/fs.ts` + `transfers.ts` (`--roots`/`BRIDGE_ROOTS`, default root `downloads` -> `<dataDir>/files`; upload dir defaults to `Downloads` under it); tests `node --test bridge/test/info.test.ts bridge/test/pairing.test.ts bridge/test/fs_transfers.test.ts`; `bridge/data/` is gitignored)
- `CHANGELOG.md` — every released version

## Compatibility
- Target HarmonyOS 7.0 / API 26.
- Verify APIs against the installed SDK at `D:\DevEco Studio\sdk\default`.
- Do not assume Node.js APIs are available.
- `/api` is experimental: after any OpenCode upgrade, re-read `GET /openapi.json`.
