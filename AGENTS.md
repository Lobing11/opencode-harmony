# OpenCode Harmony — AGENTS.md

## Project
A native OpenCode client for HarmonyOS 7.0 (API 26), written in ArkTS/ArkUI.
The phone is a client only: OpenCode Server runs on a PC and is reached over the local network.

- Repo: https://github.com/Lobing11/opencode-harmony (public)
- Project name: `OpenCodeHarmony` (directory); repo name `opencode-harmony`
- Bundle name: `com.lobing.opencodeharmony`
- Template: Empty Ability, Stage model, Application
- Version: `0.4.0` / `versionCode 40000` — see `docs/CONVENTIONS.md` before changing it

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
- `prompt` returns as soon as the message is queued. The answer arrives on `/api/event`.

## Platform gotchas (verified against SDK 26)
- HTTP uses `@ohos.net.http`; the app needs `ohos.permission.INTERNET`.
- SSE uses `HttpRequest.requestInStream()` plus `on('dataReceive')`.
  Chunks arrive as `ArrayBuffer`s that do not line up with SSE frames: keep a buffer,
  split on the event delimiter, and decode UTF-8 incrementally.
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
- ArkWeb keeps its own cleartext policy (default-deny since API 20) and is **not** covered by
  `base-config`. If M4 renders Markdown in a Web component that loads `http://` resources,
  add a `component-config` entry for it.
- Credentials go in `@ohos.security.asset` (Asset Store Kit). `preferences` is not secure storage.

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
- `docs/CONVENTIONS.md` — names, version formula, branches, commit format
- `CHANGELOG.md` — every released version

## Compatibility
- Target HarmonyOS 7.0 / API 26.
- Verify APIs against the installed SDK at `D:\DevEco Studio\sdk\default`.
- Do not assume Node.js APIs are available.
- `/api` is experimental: after any OpenCode upgrade, re-read `GET /openapi.json`.
