# OpenCode Harmony Bridge 协议（v0.1）

> 状态：**草案冻结（V1.1-07，2026-12-20）** · 适用 Bridge 骨架 `bridge/`（D8：Node.js + TypeScript，零运行时依赖）  
> 上游：`docs/ROADMAP.md` §3.2/§5、`docs/PRD_V1.1.md`、`docs/POC_V1.1.md`（V1.1-02~06 实测）  
> 下游：V1.1-08（配对与安全）、V1.1-09（文件 API）、V1.1-10（传输引擎）、V1.1-11~13（客户端）、V1.1-15（契约测试）、V1.1-16（端到端）

## 1. 传输、命名与版本化

| 项 | 约定 |
|---|---|
| 传输 | **HTTPS（TLS 1.2/1.3）**，REST 控制面 + 二进制分片；WebSocket 留给 V1.2 终端/长任务（v0.1 不定义 WS 端点） |
| 监听 | 默认 `0.0.0.0:4098`（`--host`/`--port`、`BRIDGE_HOST`/`BRIDGE_PORT`）；端口不得与 OpenCode 4096 冲突 |
| 前缀 | 所有设备接口在 `/api/v1` 下；健康检查为 `GET /health` |
| 编码 | JSON 为 UTF-8（`Content-Type: application/json; charset=utf-8`）；二进制分片/下载为 `application/octet-stream` |
| 时间 | ISO 8601 UTC 字符串（如 `2026-12-20T06:11:13.912Z`）；时长单位 ms；大小/偏移单位字节（整数） |
| ID | 不透明字符串（客户端不得解析其结构） |
| 缓存 | 所有 API 响应 `Cache-Control: no-store` |
| 身份字段 | `GET /api/v1/info`：`service`（`opencode-harmony-bridge`）、`name`、`version`（Bridge 语义化版本，当前 `0.1.0`）、`protocolVersion`（本文件定义 `0.1`）、`status`、`capabilities`、`uptimeSeconds`、`time` |
| 能力发现 | `capabilities` 列出当前可用的能力：`health`（V1.1-06 已实现）、`pairing`（V1.1-08）、`fs`（V1.1-09）、`transfers`（V1.1-10）。客户端必须先探测并按能力启用功能 |

**版本化规则**：v1 内只做向后兼容的新增（新增端点、可选字段、新 `capabilities` 值），客户端必须忽略未知字段；任何破坏性变更（删字段、改语义、改状态码）必须新开 `/api/v2` 并递增 `protocolVersion`。本文件随协议变化更新并在 §10 记录变更。

## 2. 安全模型

1. **TLS 自签名 + 证书固定**：Bridge 首次启动生成或加载自签名证书（PEM），证书指纹 `fp` = 证书 DER 的 SHA-256（小写十六进制 64 字符）。手机在配对时获得并固定该证书（V1.1-05 实测：系统默认 CA 会以 `2300060` 拒绝自签名证书；把 PEM 存到沙箱并通过 `HttpRequestOptions.caPath` 传入即可成功校验；也可使用 `certificatePinning`/`remoteValidation`）。后续所有 HTTPS 请求必须固定该证书；指纹变化时拒绝连接并提示重新配对。
2. **设备令牌**：除公开端点外所有请求带 `Authorization: Bearer <token>`；令牌为 32 字节随机数的 base64url（43 字符），Bridge 只保存其 SHA-256 哈希与设备记录，手机只保存在 Asset Store Kit。**任何日志、错误响应不得包含令牌、配对码或 Authorization 头**。
3. **公开端点**（无需令牌）：`GET /health`、`GET /api/v1/info`、`GET /api/v1/pairing/cert`、`POST /api/v1/pairing/verify`。
4. **PC 本地管理端点**：`POST /api/v1/pairing/start` 仅接受来自回环地址（`127.0.0.1`/`::1`）的连接（Bridge 控制台/PC 本地脚本调用），非回环返回 `403 forbidden_admin`；不得暴露到局域网。
5. **路径沙箱**：文件访问只接受 `root`（允许根目录 ID）+ 相对路径；Bridge 对每个路径做规范化 + realpath 校验，拒绝 `..`、绝对路径、盘符/UNC、符号链接逃逸。
6. **临时文件**：上传先写 `.part` 临时文件（命名不对客户端暴露、不出现在 `fs/list` 中），校验通过后同目录原子重命名。

## 3. 通用响应格式

- 公开端点 `GET /health` 与 `GET /api/v1/info` 保持扁平 JSON（V1.1-06 已实现，见 §5.1）。
- 其余成功响应统一为 `{ "data": ... }`；列表响应为 `{ "data": [ ... ], "cursor": "<opaque>" | null }`。
- 错误响应统一为：

```json
{ "error": { "code": "conflict", "message": "Target file already exists", "retryable": false, "details": { "existing": { "name": "report.pdf", "size": 2400000, "modifiedAt": "2026-12-19T08:00:00.000Z" } } } }
```

`message` 面向开发者（英文短句，不含路径外的敏感信息）；`details` 可选，键随错误码定义；`retryable=true` 表示客户端可在退避后自动重试。推荐客户端超时：连接 10s、普通控制请求 15s、分片 PUT 响应 30s、下载空闲读超时 60s（V1.1-05 实测 512KiB 分片上传 30MB 耗时 3.25s）。

## 4. 端点总览

| 方法与路径 | 鉴权 | 能力 | 用途 |
|---|---|---|---|
| `GET /health` | 公开 | health | 轻量健康检查 |
| `GET /api/v1/info` | 公开 | health | 服务身份、版本、协议版本、能力 |
| `GET /api/v1/pairing/cert` | 公开 | pairing | 获取 Bridge 证书 PEM 与 SHA-256 指纹（信任引导） |
| `POST /api/v1/pairing/start` | 仅回环 | pairing | PC 端发起配对，生成 6 位配对码与二维码载荷 |
| `POST /api/v1/pairing/verify` | 公开（配对会话有效期内） | pairing | 手机用配对码换取设备令牌 |
| `GET /api/v1/fs/roots` | Bearer | fs | 列出允许根目录 |
| `GET /api/v1/fs/list` | Bearer | fs | 列出目录（游标分页、服务端排序） |
| `GET /api/v1/fs/stat` | Bearer | fs | 文件/目录元信息 |
| `POST /api/v1/transfers` | Bearer | transfers | 创建上传或下载任务（含冲突处理） |
| `GET /api/v1/transfers/{id}` | Bearer | transfers | 查询任务状态与已确认偏移（续传依据） |
| `PUT /api/v1/transfers/{id}/chunk?offset=N` | Bearer | transfers | 上传分片（offset 必须等于已确认值） |
| `POST /api/v1/transfers/{id}/complete` | Bearer | transfers | 完成上传（校验并原子提交）或确认下载校验结果 |
| `GET /api/v1/transfers/{id}/content` | Bearer | transfers | 下载文件内容（流式，支持 `Range` 续传） |
| `DELETE /api/v1/transfers/{id}` | Bearer | transfers | 取消任务并清理 `.part`（可保留分段） |

`POST /api/v1/pairing/start` 按上一节属于 PC 本地管理端点；其余 `/api/v1/*` 端点均需 Bearer 令牌（除明确标注公开者）。

## 5. 配对与鉴权

### 5.1 健康检查与身份（V1.1-06 已实现字段）

`GET /api/v1/info` → `200`：

```json
{
  "service": "opencode-harmony-bridge",
  "name": "OpenCode Harmony Bridge",
  "version": "0.1.0",
  "protocolVersion": "0.1",
  "status": "ok",
  "capabilities": ["health", "pairing"],
  "uptimeSeconds": 9,
  "time": "2026-12-20T06:11:13.912Z"
}
```

`GET /health` → `200` `{ "status": "ok", "uptimeSeconds": 9 }`。

### 5.2 发起配对（PC 本地）

`POST /api/v1/pairing/start`（仅回环来源；请求体可省略）：

请求（可选）：`{ "advertiseHost": "192.168.2.26", "port": 4098 }`（不传则由 Bridge 选择非回环局域网 IPv4 与监听端口）。

成功 `200`：

```json
{
  "data": {
    "code": "482913",
    "ttlSeconds": 300,
    "expiresAt": "2026-12-20T06:16:13.912Z",
    "host": "192.168.2.26",
    "port": 4098,
    "certFingerprint": "a1b2c3...（64 位小写十六进制）",
    "qrPayload": "ochb://pair?v=1&host=192.168.2.26&port=4098&code=482913&fp=a1b2c3..."
  }
}
```

规则：
- 配对码为 **6 位数字**，默认 TTL **300 秒**，**一次性**；新的 `pairing/start` 立即作废之前未完成的配对。
- 同一配对码最多允许 **5 次错误尝试**，超过后该配对会话失效并返回 `pairing_too_many_attempts`；必须重新 `start`。
- `qrPayload` 固定格式：`ochb://pair?v=1&host=<host>&port=<port>&code=<6位数字>&fp=<certFingerprint>`；参数值做 URL 编码；`fp` 为证书 DER 的 SHA-256 小写十六进制。二维码由 Bridge 控制台展示（终端/本地页面），不包含令牌。
- Bridge 控制台同时显示分组指纹（如 `A1:B2:...` 供手动配对核对）。

### 5.2.1 获取 Bridge 证书（信任引导）

`GET /api/v1/pairing/cert`（公开）返回 Bridge 当前 TLS 证书与指纹：

```json
{ "data": { "certPem": "-----BEGIN CERTIFICATE-----...", "fingerprint": "<64 位小写十六进制>" } }
```

客户端在建立信任前可读取该公开信息（证书本身是公开的），但必须将其与二维码中的 `fp` 或 PC 控制台显示的指纹比对，一致后把 PEM 保存到沙箱并以 `caPath`（或证书固定）用于 `pairing/verify` 及后续全部请求；不一致必须中止配对。TLS 不可用时返回 `503 service_unavailable`。

### 5.3 手机校验配对码

`POST /api/v1/pairing/verify`（HTTPS；配对码有效期内无需令牌）：

请求：`{ "code": "482913", "deviceName": "nova 14 Ultra" }`（`deviceName` 1–64 字符，可省略默认 `Unknown device`）。

成功 `200`（令牌只在此响应出现一次）：

```json
{
  "data": {
    "deviceId": "dev_7c1e...",
    "token": "<43 字符 base64url>",
    "bridgeName": "My-PC",
    "protocolVersion": "0.1",
    "serverTime": "2026-12-20T06:12:00.000Z",
    "certFingerprint": "a1b2c3...（64 位小写十六进制）"
  }
}
```

规则：
- 成功即消费配对码（一次性，再次使用返回 `pairing_code_used`）；成功响应中的 `token` 只显示一次，客户端必须写入 Asset Store Kit。
- `deviceName` 保存为设备显示名；单台 Bridge 最多 **16** 台配对设备，超出返回 `409 device_limit_reached`（需在 Bridge 控制台删除旧设备）。
- 令牌默认**长期有效**直至在 Bridge 控制台移除该设备；手机“解绑”仅删除本机令牌与记录（PRD D4），不提供远程吊销界面。
- 失败分类：`400 pairing_not_active`（无进行中的配对/已被新 start 作废/已超尝试次数）、`400 pairing_code_expired`、`400 pairing_code_used`、`400 pairing_code_invalid`（码错误，含剩余尝试次数的 `details.attemptsRemaining`）、`429 pairing_too_many_attempts`（超过 5 次，配对失效）、`400 invalid_argument`（字段格式非法）。
- 响应中的 `certFingerprint` 供客户端与自己固定/展示的指纹做一致性校验。

### 5.4 设备令牌校验

- 请求头：`Authorization: Bearer <token>`；缺失 → `401 missing_token`；不匹配/已移除 → `401 invalid_token`。
- Bridge 用常量时间比较令牌哈希；令牌持久化只存 `sha256(token)`，不存明文。

## 6. 文件 API（`fs` 能力，V1.1-09 实现）

### 6.1 路径规则（必须严格执行）

- 所有客户端路径均为 **相对路径**，使用 `/` 分隔，UTF-8；不允许前导 `/`、空段、`.`、`..`、NUL/控制字符、Windows 盘符（`C:`）与反斜杠、UNC 路径。
- 请求必须带 `root`（来自 `fs/roots`）。服务端把相对路径拼接到该根目录后做 `canonical/realpath` 校验：解析后的真实路径必须仍位于该根的允许目录内；符号链接逃逸、目录穿越 → `403 path_outside_root`；格式非法 → `400 path_invalid`。
- 内部临时文件（`.part` 等）不出现在列表中、不可直接访问。
- 允许根目录由 Bridge 配置（`allowedRoots: [{id, name, path, readOnly?}]`），默认 `Downloads` 等由用户配置；不向客户端暴露宿主绝对路径。

### 6.2 `GET /api/v1/fs/roots`

→ `200` `{ "data": [ { "id": "downloads", "name": "Downloads", "readOnly": false } ] }`。

### 6.3 `GET /api/v1/fs/list?root=<id>&path=<rel>&cursor=<opaque>&limit=<n>`

- `path` 省略或空串表示根目录；`limit` 默认 200、最大 500；`cursor` 来自上一页响应。
- 响应：

```json
{
  "data": [
    { "name": "Projects", "type": "dir", "size": 0, "modifiedAt": "2026-12-19T08:00:00.000Z" },
    { "name": "report.pdf", "type": "file", "size": 3245120, "modifiedAt": "2026-12-19T09:30:00.000Z", "utd": "general.pdf" }
  ],
  "cursor": null
}
```

- 排序在服务端完成：目录在前、文件在后，同类型按名称升序（不区分大小写）。目录 `size` 固定为 0。
- 分页：`cursor=null` 表示结束；游标对目录内容变化尽量稳定，客户端可分页累积（V1.1 客户端只用于 RemotePickPage 只读选择）。
- 错误：`400 path_invalid`、`403 root_not_allowed`、`403 path_outside_root`、`404 path_not_found`、`400 not_a_directory`（路径为文件时）、`403 permission_denied`。

### 6.4 `GET /api/v1/fs/stat?root=<id>&path=<rel>`

→ `200` `{ "data": { "name": "report.pdf", "type": "file", "size": 3245120, "modifiedAt": "2026-12-19T09:30:00.000Z" } }`；不存在 `404 file_not_found`。

## 7. 传输 API（`transfers` 能力，V1.1-10 实现）

### 7.1 状态机

`preparing → queued → transferring → verifying → completed`，失败/取消进入终态 `failed` / `canceled`（`completed/failed/canceled` 为终态）。V1.1 不提供 `paused`（暂停/继续属于 V1.3）。

### 7.2 创建任务 `POST /api/v1/transfers`

**上传**（手机 → PC）：目标目录默认根下的 `Downloads`；

请求：

```json
{ "direction": "upload", "root": "downloads", "dir": "Downloads", "name": "report.pdf", "size": 3245120, "sha256": "<整文件 SHA-256 小写十六进制>", "chunkSize": 524288, "conflictPolicy": "keepBoth" }
```

- `name` 必须是不含路径分隔符的文件名；`dir` 省略时默认 `Downloads`（相对 `root`，须通过 §6.1 校验）；`size` ≥ 0 整数；`sha256` 为 64 位小写十六进制；`chunkSize` 可省略（默认/推荐 524288，范围 64KiB–4MiB）。
- `conflictPolicy`：可选 `keepBoth`（另存为 `name (1).ext`）或 `overwrite`（校验通过后替换既有文件）；未提供且目标已存在 → `409 conflict`（`details.existing = {name,size,modifiedAt}`）；客户端可选“跳过”而不发请求，或带策略重试。写入中使用同目录 `.part` 临时文件，失败/取消不得破坏既有文件（覆盖场景）。
- 成功 `200`：

```json
{ "data": { "transferId": "tr_...", "direction": "upload", "status": "transferring", "chunkSize": 524288, "maxChunkSize": 4194304, "remotePath": "Downloads/report.pdf", "receivedBytes": 0, "totalBytes": 3245120 } }
```

**下载**（PC → 手机）：

请求：`{ "direction": "download", "root": "downloads", "path": "Documents/report.pdf" }`（本地同名冲突由手机端自行处理）。

成功 `200`：

```json
{ "data": { "transferId": "tr_...", "direction": "download", "status": "ready", "size": 3245120, "sha256": "<整文件 SHA-256>", "modifiedAt": "2026-12-19T08:00:00.000Z", "downloadUrl": "/api/v1/transfers/tr_.../content" } }
```

- 文件不存在 → `404 file_not_found`；根/路径非法同 §6.1。
- 服务端对并发活动任务数设上限（建议 4）；超出 → `429 transfer_limit_reached`。

### 7.3 查询与续传偏移 `GET /api/v1/transfers/{id}`

→ `200`：

```json
{ "data": { "transferId": "tr_...", "direction": "upload", "status": "transferring", "size": 3245120, "receivedBytes": 1572864, "sha256": "<声明/目标 SHA-256>", "remotePath": "Downloads/report.pdf", "error": null, "createdAt": "...", "updatedAt": "...", "completedAt": null } }
```

- **续传依据**：上传任务 `receivedBytes` 为 Bridge 已确认写入 `.part` 的字节数（`nextOffset`）；重试/恢复时客户端先查本接口，再从 `receivedBytes` 继续（V1.1 断网重试续传；跨重启完整续传属 V1.3）。
- 终态 `failed` 时 `error` 为 `{ "code": "...", "message": "..." }`；未知任务 `404 transfer_not_found`。

### 7.4 上传分片 `PUT /api/v1/transfers/{id}/chunk?offset=<n>`

- 请求头 `Content-Type: application/octet-stream`；请求体为一块原始字节（1 字节～4 MiB；推荐 512 KiB，V1.1-05 实测 60×512KiB 上传 30MB 用时 3.25s）。
- `offset` 必须等于 Bridge 当前 `receivedBytes`；否则 `409 offset_mismatch`（`details.expectedOffset`），客户端据此重新查询状态并对齐。
- 成功 `200`：`{ "data": { "transferId": "tr_...", "receivedBytes": 2097152, "nextOffset": 2097152, "totalBytes": 3245120 } }`。
- 超长分片 → `413 chunk_too_large`；超过 `size` → `409 size_exceeded`；非上传任务/状态错误 → `409 transfer_state`；磁盘不足 → `507 insufficient_storage`。

### 7.5 完成并提交 `POST /api/v1/transfers/{id}/complete`

- 上传请求体：`{ "sha256": "<客户端计算的整文件 SHA-256>" }`。Bridge 校验 `receivedBytes == size` 且 `.part` 的 SHA-256 等于声明 `sha256`，然后同目录原子重命名为最终文件（按冲突策略的最终名），返回 `200`：

```json
{ "data": { "transferId": "tr_...", "status": "completed", "remotePath": "Downloads/report (1).pdf", "size": 3245120, "sha256": "<hex64>", "verified": true, "completedAt": "..." } }
```

- 未收齐 → `409 incomplete`（`details.receivedBytes/totalBytes`）；校验不一致 → `422 checksum_mismatch`（`details.expected/actual`），`.part` 保留供重试或由客户端 `DELETE`；重复 complete 对已完成任务返回当前 `completed` 状态（幂等）。
- 下载确认：客户端本地校验成功后 `POST /api/v1/transfers/{id}/complete`，请求体 `{ "sha256": "<客户端计算值>" }`；与创建时 `sha256` 一致则标记 `completed`，否则 `422 checksum_mismatch`。

### 7.6 下载内容 `GET /api/v1/transfers/{id}/content`

- 仅下载任务可用；流式返回文件字节（`Content-Type: application/octet-stream`、`Content-Length`、`Accept-Ranges: bytes`、`X-Content-SHA256: <hex64>`）。
- 续传：请求头 `Range: bytes=<offset>-` → `206 Partial Content`（`Content-Range: bytes <start>-<end>/<total>`）；服务端若无法满足 Range 可回退 `200` 全量（客户端从 0 重下）；非法范围 → `416 range_not_satisfiable`。
- 客户端先写 `<最终名>.part`，边收边算 SHA-256；结束后与任务 `sha256` 比对一致再原子改名并调用 `complete`；不一致则删除临时文件并标记失败（可重试）。

### 7.7 取消 `DELETE /api/v1/transfers/{id}`

- 默认删除 `.part` 并置为 `canceled`；`?retainPart=true` 时保留 `.part` 以支持后续续传（V1.3 策略，V1.1 客户端默认不保留）。
- 响应 `200` `{ "data": { "transferId": "tr_...", "status": "canceled" } }`；对已 `canceled` 再次 DELETE 幂等返回 `canceled`；对 `completed` 返回 `409 transfer_state`。
- 下载取消：手机端 `destroy()` 中断 GET 后仍应调用本接口释放服务端任务。

### 7.8 客户端交互约定（与 PRD §6.3/§6.4/§6.6 对齐）

- 串行队列（并发 1）；每个文件一个 transfer；失败不阻塞后续任务。
- 网络类错误（连接/超时/断流）自动重试最多 2 次（间隔 2s/4s）：上传先 `GET` 状态取 `receivedBytes` 从该 offset 继续；下载用 `Range` 从本地 `.part` 大小续传。
- 401 `invalid_token` 不自动重试；403/404/409/413/422/507 不自动重试，交由 UI 展示与用户处理。
- 上传取消：停止后续分片并 `DELETE`；下载取消：`destroy()` + `DELETE`。

## 8. 错误码总表

| HTTP | code | retryable | 含义 / 客户端处理 |
|---|---|---|---|
| 400 | `bad_request` | 否 | 请求格式错误（JSON 无法解析等） |
| 400 | `invalid_argument` | 否 | 参数缺失/越界（端口、limit、分片大小、deviceName 等） |
| 400 | `path_invalid` | 否 | 路径含 `..`、前导 `/`、控制字符、盘符、反斜杠等 |
| 400 | `not_a_directory` | 否 | 目标路径不是目录 |
| 400 | `pairing_not_active` | 否 | 没有进行中的配对（未 start/被作废/已超尝试次数） |
| 400 | `pairing_code_expired` | 否 | 配对码超过 TTL（300s） |
| 400 | `pairing_code_used` | 否 | 配对码已被成功使用 |
| 400 | `pairing_code_invalid` | 否 | 配对码错误（`details.attemptsRemaining`） |
| 401 | `missing_token` | 否 | 缺少 `Authorization: Bearer` |
| 401 | `invalid_token` | 否 | 令牌无效/设备已移除；客户端提示重新配对 |
| 403 | `forbidden_admin` | 否 | `pairing/start` 只允许回环来源 |
| 403 | `root_not_allowed` | 否 | `root` 未配置或不允许访问 |
| 403 | `path_outside_root` | 否 | 规范化/realpath 后逃逸出允许根（含符号链接） |
| 403 | `permission_denied` | 否 | 无文件系统权限/根只读 |
| 404 | `not_found` | 否 | 路由不存在 |
| 404 | `path_not_found` / `file_not_found` | 否 | 目录或文件不存在 |
| 404 | `transfer_not_found` | 否 | 任务 ID 不存在（重启后内存任务丢失时客户端标记失败可重试） |
| 405 | `method_not_allowed` | 否 | 方法不允许 |
| 409 | `conflict` | 否 | 目标文件已存在且未给冲突策略 |
| 409 | `offset_mismatch` | 否（先重新同步） | 分片 offset 与 `receivedBytes` 不一致（`details.expectedOffset`） |
| 409 | `transfer_state` | 否 | 当前状态不允许该操作（如完成后再写分片） |
| 409 | `incomplete` | 否 | complete 时数据未收齐（`details.receivedBytes/totalBytes`） |
| 409 | `size_exceeded` | 否 | 分片使总大小超过声明的 `size` |
| 409 | `device_limit_reached` | 否 | 已配对设备达上限（16） |
| 413 | `chunk_too_large` | 否 | 分片超过 4 MiB |
| 416 | `range_not_satisfiable` | 否 | `Range` 越界或格式错误 |
| 422 | `checksum_mismatch` | 否 | SHA-256 与声明不一致（`details.expected/actual`） |
| 429 | `pairing_too_many_attempts` | 否 | 配对码错误尝试超过 5 次，配对失效需重新 start |
| 429 | `transfer_limit_reached` | 是（退避后） | 并发传输任务达到上限 |
| 500 | `internal_error` | 是 | 服务内部错误 |
| 507 | `insufficient_storage` | 否 | Bridge 磁盘空间不足 |
| 503 | `service_unavailable` | 是 | 暂时不可用/正在关闭 |

约定：所有错误响应体为 `{ "error": { "code", "message", "retryable", "details"? } }`；`retryable=true` 仅表示可在退避后重试，不代表自动无限重试（客户端按 §7.8 限制次数）。

## 9. 安全与日志

- 日志只记录：时间、事件、HTTP 方法、路径（不含查询串中的敏感值）、状态码、耗时；**绝不记录** `Authorization`、令牌、配对码、文件内容、请求体。
- 访问日志中的路径若包含用户文件名，按原样记录路径即可（属于文件名不是凭据）；错误 `message` 不回显令牌/配对码。
- Bridge 状态文件（设备列表、令牌哈希、证书/密钥）保存在 Bridge 数据目录，不进入仓库；证书私钥权限仅当前用户可读（见 V1.1-08 实现）。
- 手机端：设备令牌存 Asset Store Kit；不把令牌写入 preferences/日志（与 PRD D4/D7、AGENTS 规则 5/6 一致）。

## 10. 变更记录与后续

| 版本 | 日期 | 变更 |
|---|---|---|
| 0.1 | 2026-12-20 | 初版冻结（V1.1-07）：health/info、配对/令牌、fs 只读列表与 stat、分片上传/下载/续传/取消、错误码、版本化；与 V1.1-06 骨架字段一致 |
| 0.1（补充） | 2026-12-20 | V1.1-08 实现补充：公开端点 `GET /api/v1/pairing/cert`（PEM + 指纹）用于证书信任引导；`capabilities` 增加 `pairing` |

- 契约测试（V1.1-15）：以本文件为源，覆盖路径校验（`..`/symlink/绝对路径）、配对码 TTL/一次性/尝试上限、令牌 401、offset 续传、SHA-256 不一致、409 冲突策略、404/405/500 结构。
- 未定义（后续版本）：删除/重命名/新建目录/回收站（V1.3）、SSH/SFTP（V1.2）、WebSocket 终端（V1.2）、多设备并发任务管理（V1.3）。
