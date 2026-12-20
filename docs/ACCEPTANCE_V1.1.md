# V1.1 Sprint 3 验收记录（V1.1-16 ~ V1.1-20）

> 真机：nova 14 Ultra / OpenHarmony 7.0.0.111（HarmonyOS 7.0 / API 26）
> 主机：Windows 11 x64（PC 局域网 IPv4 `192.168.2.26`，系统 Node v24.14.1 / 内置 Node v24.14.1）
> 日期：2026-12-20

## V1.1-16 端到端联调（Windows 11 + nova 真机）

### 环境与链路

- Bridge：Node.js + TypeScript 零依赖实现，HTTPS + 自签证书（证书 SHA-256 指纹 `2f:a7:20:2f:ff:ef:5c:27:77:c3:46:42:77:ec:b2:d8:12:50:3b:88:15:ef:05:99:3f:00:46:99:b4:e2:5a:18`），启动命令：
  `node bridge/src/main.ts --host 0.0.0.0 --port 4098 --data-dir bridge/data/v1111`
- PC 网络：`ipconfig` 显示 IPv4 `192.168.2.26`；真机 `ping 192.168.2.26` 1 发 1 收、0% 丢包、RTT 12 ms → 手机与 PC 在同一 Wi-Fi 网段。
- 主测试链路：真机以 `192.168.2.26:4098` 手动配对（证书指纹逐段核对一致），设备列表显示“Bridge 电脑 · 192.168.2.26:4098 / 在线”。
- 断网续传链路：使用仓库既有 `hdc rport tcp:4098 tcp:4098` 回退，把设备回环 `127.0.0.1:4098` 映射到主机，另行配对 `127.0.0.1:4098` 设备；通过在传输中执行 `hdc fport rm tcp:4098 tcp:4098` / `hdc rport tcp:4098 tcp:4098` 模拟网络断开与恢复（Bridge 进程不重启、内存任务与 `.part` 保留）。

### 测试数据

- 100MB 单文件：`och_e2e_100MB.bin`，104,857,600 字节，SHA-256 `11889372474b0a3b70916526be0ccb131254f0dcb80862f8be10cb8521fd643c`（两端独立计算）。
- 20 文件批量：`och_batch_01.bin` ~ `och_batch_20.bin`，每个 262,144 字节（合计 5,242,880 字节），逐文件 SHA-256 清单校验。

### 结果

| 场景 | 结果 | 数据 |
|---|---|---|
| 100MB 单文件上传（LAN） | 通过 | 104,857,600 B；从选择确认到远端文件落盘且 SHA-256 一致 12,503 ms（约 8.39 MB/s，含沙箱转存与拍照… 哈希前置）；Bridge 侧 `Downloads/och_e2e_100MB.bin` SHA-256 与源一致 |
| 100MB 单文件下载（LAN） | 通过 | 从点击 `下载(1)` 到沙箱文件 104,857,600 B 且 SHA-256 一致 20,126 ms（约 5.21 MB/s）；沙箱 `files/downloads/dev_18bc284b772cf664/och_e2e_100MB.bin` 拷回 PC 后 SHA-256 与源一致 |
| 20 文件批量上传（LAN） | 通过 | 20/20 文件落盘，20 个文件 SHA-256 与大小 0 不匹配；核对待收尾时剩余 5.1 s；同批串行队列、冲突策略无弹窗（远端无同名文件） |
| 20 文件批量下载（LAN） | 通过 | 20/20 文件落入沙箱目录，逐个回传 PC 计算 SHA-256，0 不匹配；从点击 `下载(20)` 到 20 个文件收齐 11,680 ms（合计 5,242,880 B） |
| 断网后重试续传（rport 回退链路） | 通过 | 上传 100MB 中途切断映射，切断时 Bridge `.part` 已收 3,145,728 B；保持断开 11 s（自动重试 2 s/4 s 耗尽后任务置“上传失败 / 网络中断，可重试续传”）；恢复映射后待重试前 `.part` 3,686,082 B；点击 `[重试]` 后 11,239 ms 完成，最终文件 104,857,600 B、SHA-256 一致、`.part` 已清理 |

### 联调中发现并修复的缺陷

- **100MB 上传导致主线程阻塞被系统回收**：选择 100MB 文件后应用进程在约 11 s 被系统回收（`onAbilityDied` / `onProcessDied`），Bridge 未收到创建传输请求。定位为 `LocalTransferFileStore.hashFile` 使用纯 JS SHA-256 同步遍历整文件，阻塞 UI 线程触发看门狗；下载写入器同样逐块使用纯 JS 哈希存在风险。修复：`storage/LocalTransferFileStore.ets` 改用 `@kit.CryptoArchitectureKit` 原生 `Md('SHA256')` 分块 `updateSync`/`digestSync`，并在读取循环中每个 1 MiB 块让出事件循环（`setTimeout 0`）；下载写入器与续传已有 `.part` 的哈希也改为原生增量 `Md`。修复后重测上述 100MB 上传/下载与续传全部通过。

## V1.1-17 安全专项（路径穿越 / symlink 逃逸 / 越权 / 错误令牌 / 丢包重传 / 日志凭据扫描）

### 环境与方法

- 独立 Bridge 实例：`node bridge/src/main.ts --host 127.0.0.1 --port 4098 --data-dir bridge/data/security3 --log-file bridge/data/server.log`（全新根目录 `bridge/data/security3/files`，JSON 结构化日志写入 `bridge/data/server.log`；配对二维码与 6 位码仅输出到交互控制台，不写入日志文件）。
- 测试脚本：PC 侧 Node HTTPS 客户端（校验证书 `bridge-cert.pem`），通过 `POST /api/v1/pairing/start` + `/verify` 取得设备令牌（脚本不打印令牌/配对码），对 API 执行 38 项断言；所有请求体中的令牌/配对码均不写入任何文档或日志。
- 符号链接逃逸：在允许根内 `files/Downloads/escape` 创建 Windows junction 指向根外目录 `security3/outside_dir`（含 `secret.txt`），测试后已删除 junction。

### 结果（38/38 通过）

| 类别 | 用例与结果 |
|---|---|
| 配对/令牌 | 5 次错误配对码后第 5 次返回 `429 pairing_too_many_attempts`；随后正确配对码返回 `400 pairing_not_active`（已失效）；新配对码 `verify` 返回 200 并签发令牌；无令牌 `GET /fs/roots` → `401 missing_token`；伪造令牌 → `401 invalid_token`；有效令牌 → 200 |
| 路径穿越 | `..`、`../outside_dir`、`a/../../outside`、`/etc/passwd`、`C:/Windows/win.ini`、`C:\\Windows\\win.ini`、反斜杠路径、NUL 控制字符、`..\\outside.txt` 全部 `400 path_invalid` |
| 越权/根隔离 | `root=nope` → `403 root_not_allowed`；上传 `name=../evil.txt` → `400 invalid_argument` 拒绝；上传 `dir=../x` → `400 path_invalid`；下载 `path=../outside.txt` → `400 path_invalid` |
| symlink 逃逸 | `GET /fs/list?path=Downloads/escape` → `403 path_outside_root`；`/fs/stat?path=Downloads/escape/secret.txt` → `403 path_outside_root`；下载 `Downloads/escape/secret.txt` → `403 path_outside_root`；根目录列表不显示逃逸项且保留正常文件 `legit.txt` |
| 丢包/重传/边界 | 分片 offset=0 成功后重复发送 offset=0 → `409 offset_mismatch`(`expectedOffset=5`)；跳号 offset=7 → `409 offset_mismatch`(`expectedOffset=5`)；补齐后错误 SHA complete → `422 checksum_mismatch` 且任务置 failed，`DELETE` 清理成功 200；重新创建任务正确分片 + complete → 200 `verified=true`；已完成任务再 DELETE → `409 transfer_state`；下载 Range `bytes=4-` → `206` 返回 `456789` 与 `Content-Range`；越界 Range `bytes=999-` → `416 range_not_satisfiable`；超过 4MiB 分片 → `413 chunk_too_large` |

### 日志凭据扫描

- 结构化日志文件：`bridge/data/server.log`（共 60 行）。
- 脚本扫描（在测试脚本内对实际令牌/配对码字面量与关键词做匹配）：`tokenLiteralHits=0`、`pairingCodeLiteralHits=0`、`authorizationHits=0`、`bearerHits=0`、`passwordHits=0`、`pairingCodePatternHits=0`、`tokenWordHits=0`。
- 独立命令复核：`grep -Eic 'authorization|bearer|password|密码|pairing_code|code=|token' bridge/data/server.log` → **0**。

### 安全加固改动（不修改协议/PRD）

- Bridge 新增 `--log-file <file>` / `BRIDGE_LOG_FILE`（默认 `<dataDir>/server.log`）：仅结构化日志（访问日志、启动/关闭、pairing/auth 事件）写入日志文件；配对二维码与 6 位码通过 `runtime.ui` 仅输出到交互控制台，不落盘。
- `pairing_failed` / `auth_failed` 结构化日志只记录归一化 `reason`（`invalid` / `expired` / `used` / `not_active` / `too_many_attempts` / `device_limit` / `missing` / `invalid` / `rejected`），不再写含 `code`/`token` 字样的错误码字符串，也不记录配对码/令牌/Authorization。
- 说明：协议未定义令牌按时间过期；错误/缺失令牌（401）与配对码失效/暴破上限已通过 API 实测，配对码 300s TTL 过期与旧设备令牌拒绝由 Bridge 单测覆盖。

## V1.1-18 关于页验收（nova 14 Ultra / OpenHarmony 7.0.0.111）

| 验收项 | 结果 | 证据 |
|---|---|---|
| 版本号运行时读取 | 通过 | 关于页头部与应用信息显示 `版本 1.0.0 (1000000)`、`当前版本 1.0.0 (1000000)`（来自 `bundleManager.getBundleInfoForSelf`） |
| 开发者链接 | 通过 | 点击 `GitHub ↗` 调起系统浏览器，地址栏显示 `github.com` |
| 仓库链接 | 通过 | 点击 `Lobing11/opencode-harmony` 行调起系统浏览器，地址栏显示 `github.com` |
| 检查更新 · 已是最新（成功） | 通过 | 联网点击 `[检查更新]/[重新检查]` 实际请求 GitHub，显示 `✓ 已是最新版本` 与 `上次检查：12-20 15:36`，随后再次检查更新为 `12-20 15:38` |
| 检查更新 · 缓存（不自动请求） | 通过 | `aa force-stop` 后重启（并关闭 Wi‑Fi/飞行模式离线）直接进入关于页，仍渲染缓存结果 `✓ 已是最新版本 / 上次检查：12-20 15:38`，未停留 loading |
| 检查更新 · 失败 | 通过 | 开启飞行模式后点击 `[重新检查]`，显示错误卡片 `检查更新失败` + `当前无法连接网络，请检查网络后重试。` + `[重试]` + `[在浏览器打开 Release 页面]` + 旧缓存摘要 `上次检查结果：已是最新版本 · 12-20 15:38` |
| 检查更新 · 重试恢复 | 通过 | 关闭飞行模式恢复网络后点击 `[重试]`，恢复 `✓ 已是最新版本 / 上次检查：12-20 15:42` |
| 检查更新 · 有新版本 / 超时 | 宿主单测覆盖 | 状态机 update-available（含 v 前缀/预发布/更旧视为最新/说明摘要）与 8 秒超时分类（`UpdateRequestError(timeout)`）由 `entry/src/test/Update.test.ets` 12 条用例覆盖；真机未制造可用的“远端版本更新”与黑洞超时端点（需发布新 Release 或网络中间盒，超出本轮边界） |

### 验收中发现并修复的缺陷

- 关于页检查更新失败时，“上次检查结果”摘要仅凭旧缓存 tag 非空就展示为“有新版本 v…”，即使旧缓存 `compareResult=up-to-date` 也会误报；已修复为按缓存 `compareResult` 区分展示（`AboutPage.ets` 新增 `previousCompareResult`，仅在旧缓存为 `update-available` 时显示“有新版本”），重测离线失败时正确显示 `上次检查结果：已是最新版本 · 12-20 15:38`。

## V1.1-19 回归 v1.0.0 核心（nova 14 Ultra / OpenHarmony 7.0.0.111）

- OpenCode Server：Windows 11 本机 `opencode v2.6.4 serve --hostname 0.0.0.0 --port 4096`（沿用应用内已保存的服务器配置与口令，健康检查 200；服务器地址 `192.168.2.26:4096`）。
- 结果：

| 回归项 | 结果 | 证据 |
|---|---|---|
| 服务器配置与连接 | 通过 | 设置页已保存配置直接生效；返回首页 GET /api/project 成功显示 2 个项目（opencode / Yue） |
| 项目列表 | 通过 | 项目卡片显示名称与 canonical 路径，刷新入口可用 |
| 会话列表 | 通过 | 进入 opencode 项目显示空态“还没有会话 / 点击下方按钮新建一个会话。” |
| 新建会话 | 通过 | 新建标题 V11-Regression 创建成功，返回会话列表并选中显示会话 ID 与时间 |
| 聊天发送与 SSE 流式 | 通过 | 进入聊天页显示“实时连接已建立”；发送提示词后先出现“正在生成回复…”与流式增量（如 ## Quick Example / - Markdown renders），随后“回复已完成” |
| Markdown 渲染 | 通过 | 完成消息包含 Markdown 标题、列表与 Python 代码块（def greet(name: str) -> str: ...），经既有 ArkWeb + markdown-it 组件渲染显示 |
| SSE 断线自动重连 | 通过 | 飞行模式断网后显示“实时连接已断开，正在自动重连（第 4 次，间隔 8 秒）…”，随后继续退避到第 5 次（16 秒）；恢复网络后自动回到“实时连接已建立” |
| 单测基线不回归 | 通过 | 应用宿主单测 scripts/test.ps1 182/182（原 127 条基线 + V1.1 新增 55 条）；Bridge 契约测试 20/20（见 V1.1-20 最终复跑记录） |

## V1.1-20 文档与发布准备（发布候选，待授权发版）

- 版本号方案：按 `docs/CONVENTIONS.md` 公式 `MAJOR×1,000,000 + MINOR×10,000 + PATCH×100`，目标 `1.1.0` → `versionCode 1010000`；已写入 `CHANGELOG.md` 的 `[1.1.0]` 草稿与 `docs/ROADMAP.md` §9 记录。**未修改 `AppScope/app.json5`**（当前仍为 `1.0.0 / 1000000`），待用户授权后改号。
- 文档更新：`README.md` 更新到 V1.1 口径（发布候选说明、V1.1 新增能力、Bridge 快速开始、182 条测试基线、目录与文档索引、PoC 调试说明）；`CHANGELOG.md` 新增 `[1.1.0]` 完整变更草稿；新增 `docs/RELEASE_V1.1.md`（GitHub Release Notes 草稿、升级安装、已知限制、内测分发/验收记录、发布前待授权动作清单）；`docs/ACCEPTANCE_V1.1.md` 汇总 V1.1-16~20 验收记录；`docs/ROADMAP.md` §4/§9/退出标准已同步。
- 构建与分发：`powershell -ExecutionPolicy Bypass -File scripts/build.ps1 -Mode release -Clean` 通过，产物 `entry/build/default/outputs/default/entry-default-signed.hap`（889,979 字节；同时输出 unsigned 包 847,585 字节）；`hdc install -r` 安装成功并启动应用正常，既有配置/会话/设备/传输数据保留。
- 发布包检查：HAP 共 18 个条目；`ets/modules.abc` 中检索 6 个 PoC 调试标识（`FilePickerPocPage`、`NetworkPocPage`、`PocNetworkPage`、`PocFileStore`、`NetworkPocService`、`BackgroundTaskService`）全部 0 命中；仅 `resources.index` 残留未被引用的 PoC 文案字符串（不影响功能，后续可清理）。
- PoC 调试件处理：`pages/FilePickerPocPage.ets`、`pages/NetworkPocPage.ets`、`services/NetworkPocService.ets`、`services/BackgroundTaskService.ets`、`storage/PocFileStore.ets` 全部文件头标注 `DEBUG-ONLY`，不注册路由、不作为发布入口、不进入 `modules.abc`；启用方式写在文件头注释（在 `HomePage.pageMap` 重新注册并添加仅开发入口）。未删除文件（遵守边界）。
- 最终回归：应用宿主单测 `scripts/test.ps1` **182/182**（`Failure: 0, Error: 0`，127 条基线保留）；Bridge 契约测试 `node --test bridge/test/info.test.ts bridge/test/pairing.test.ts bridge/test/fs_transfers.test.ts` **20/20**（Node v24.14.1）。
- 发布前仍待用户授权的动作（详见 `docs/RELEASE_V1.1.md`）：① 修改 `AppScope/app.json5` 为 `1.1.0 / 1010000` 并重出 release 包；② 提交工作区变更到 `main` 并打 `v1.1.0` tag；③ 创建 GitHub Release（使用草稿说明，附 release HAP）；④ 如需内测则执行分发。