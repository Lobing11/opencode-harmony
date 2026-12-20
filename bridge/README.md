# OpenCode Harmony Bridge

PC-side companion service for OpenCode Harmony (V1.1). Node.js + TypeScript with zero runtime dependencies; TypeScript is executed directly by Node >= 24 (bundled with DevEco Studio at D:\DevEco Studio\tools\node\node.exe). Protocol: docs/BRIDGE_PROTOCOL.md (v0.1).

## Run (Windows 11)

    & "D:\DevEco Studio\tools\node\node.exe" bridge\src\main.ts

Options: --host (default 0.0.0.0), --port (default 4098), --data-dir (default bridge/data), --cert/--key (existing PEM pair), --regenerate-cert, --help. Environment: BRIDGE_HOST, BRIDGE_PORT, BRIDGE_DATA_DIR, BRIDGE_CERT, BRIDGE_KEY.

HTTPS is enabled by default with a self-signed certificate. On first start the certificate and key are generated with openssl into <data-dir>/certs/bridge-cert.pem and bridge-key.pem (RSA 2048, CA:TRUE, SAN: 127.0.0.1 + current LAN IPv4 addresses + localhost + hostname, valid 365 days; key file mode 0600). openssl must be on PATH, or supply --cert/--key. Pairing state (device records with SHA-256 token hashes only) is stored in <data-dir>/state.json. <data-dir> is gitignored and must not be committed.

## Endpoints (V1.1-08)

- GET /health : status ok + uptimeSeconds (public)
- GET /api/v1/info : service identity, version, protocolVersion, capabilities (["health","pairing"]), uptimeSeconds, time (public)
- GET /api/v1/pairing/cert : Bridge certificate PEM + SHA-256 fingerprint for trust bootstrap (public)
- POST /api/v1/pairing/start : start pairing (loopback clients only; prints QR, 6-digit code, expiry and fingerprint to the console; 6 digits, 300 s TTL, one-time, 5 wrong attempts max)
- POST /api/v1/pairing/verify : body {"code":"123456","deviceName":"nova 14 Ultra"} returns {data:{deviceId, token, bridgeName, protocolVersion, serverTime, certFingerprint}}; token is shown once
- All other /api/v1/* routes require Authorization: Bearer <device token>:
  - GET /api/v1/fs/roots ; GET /api/v1/fs/list?root=&path=&cursor=&limit= ; GET /api/v1/fs/stat?root=&path=
  - POST /api/v1/transfers (upload/download) ; GET/DELETE /api/v1/transfers/{id} ; PUT /api/v1/transfers/{id}/chunk?offset= ; POST /api/v1/transfers/{id}/complete ; GET /api/v1/transfers/{id}/content (Range supported)
  - Allowed roots: --roots <json> or BRIDGE_ROOTS (array of {id,name,path,readOnly?}); default root downloads -> <data-dir>/files (created automatically; uploads with dir=Downloads land in <data-dir>/files/Downloads)

Example (PowerShell / Git Bash curl from the PC, using the generated certificate as CA):

    curl.exe --cacert bridge\data\certs\bridge-cert.pem https://127.0.0.1:4098/api/v1/info
    curl.exe --cacert bridge\data\certs\bridge-cert.pem -X POST https://127.0.0.1:4098/api/v1/pairing/start -H "Content-Type: application/json" -d "{\"advertiseHost\":\"127.0.0.1\",\"port\":4098}"

Without --cacert the self-signed certificate is rejected by the default trust store (protocol requires the phone to pin the certificate, e.g. HttpRequestOptions.caPath).

Security notes: structured logs (JSON lines, events request/pairing_started/pairing_verified/pairing_failed/auth_failed) never contain the pairing code, device token, or Authorization header. The pairing QR/code block printed by pairing/start is the intended PC-side UI. Device tokens are stored only as SHA-256 hashes; plaintext tokens exist only in the verify response.

## Vendored dependency

bridge/vendor/qrcode-generator.cjs is qrcode-generator 1.4.4 by Kazuhiko Arase (MIT), vendored solely to render the pairing QR in the terminal. Source: https://github.com/kazuhikoarase/qrcode-generator ; license: bridge/vendor/qrcode-generator.LICENSE.txt. Only used by bridge/src/qr.ts.

## Test

    & "D:\DevEco Studio\tools\node\node.exe" --test bridge\test\info.test.ts bridge\test\pairing.test.ts

or from the bridge directory: node --test test/info.test.ts test/pairing.test.ts
