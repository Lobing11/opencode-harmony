# Changelog

本项目的所有重要变更都记录在此文件。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)，
`versionCode` 换算规则见 [docs/CONVENTIONS.md](docs/CONVENTIONS.md#2-版本规范)。

## [Unreleased]

## [1.1.0] - 2026-12-20

V1.1 完成：PC Bridge 伴随服务、设备配对与令牌管理、传输中心、远程文件选择与保存、关于页与检查更新，以及安全专项与回归验收。版本号按 docs/CONVENTIONS.md 公式 `1×1,000,000 + 1×10,000 + 0×100 = 1,010,000`，`AppScope/app.json5` 已更新为 `versionName 1.1.0` / `versionCode 1010000`。Release：<https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0>（附件 `entry-default-signed.hap`，889,980 B）。

### Added

- **PC Bridge 伴随服务（`bridge/`，Node.js + TypeScript 零运行时依赖，Node ≥ 24 直接运行 `.ts`）**
  - HTTPS 默认启用，自签证书自动生成/加载（SAN 含 127.0.0.1、LAN IPv4、localhost、主机名），公钥证书指纹引导；配对 `POST /api/v1/pairing/start`（仅回环）、`GET /api/v1/pairing/cert`、`POST /api/v1/pairing/verify`（6 位码 300s TTL、一次性、最多 5 次错误、最多 16 台设备），设备令牌只存 SHA-256 哈希
  - 鉴权 `Authorization: Bearer`；文件 API `fs/roots`、`fs/list`（游标分页、目录优先排序、隐藏内部 `.part` 与逃逸 symlink）、`fs/stat`（canonical/realpath 沙箱与路径校验）
  - 传输 API `POST /api/v1/transfers`（upload/download、冲突检测、chunkSize 64KiB–4MiB、活跃上限 4）、分片 `PUT chunk?offset=`（offset 校验/413/409）、`POST complete`（SHA-256 校验、原子提交、keepBoth/overwrite）、`GET content`（Range 206/416）、`DELETE` 取消与 `.part` 清理
  - 结构化日志 `--log-file`/`BRIDGE_LOG_FILE`（默认 `<dataDir>/server.log`，仅记录方法/路径/状态/耗时与归一化事件原因；配对二维码/6 位码仅控制台输出不落盘；日志凭据扫描 0 命中）
  - 允许根目录 `--roots`/`BRIDGE_ROOTS`，默认 root `downloads` → `<dataDir>/files`（上传默认落 `Downloads`）
- **客户端设备管理与配对**
  - 首页顶部 `[设备]`；设备列表（在线/离线/检测中逐设备检测、选中、重命名、解绑二次确认、空/错误/加载态）；配对页（`@kit.ScanKit` 扫码优先 + 手动输入地址/端口/6 位码，本地计算并与 Bridge 声明/二维码/确认页比对证书指纹；错误分类与剩余尝试次数提示）
  - 设备令牌只存 `@ohos.security.asset`；设备记录仅存偏好设置；固定证书 PEM 存沙箱并作为后续请求 `caPath`
- **传输中心**
  - 串行队列（并发 1）、状态机 `queued→preparing→transferring→verifying→completed/failed/canceled`、进度/速度（3 秒窗口）/ETA、取消、失败/取消重试按 Bridge offset 续传、网络类错误自动重试最多 2 次（2s/4s）、同名冲突四选一（保留双方/覆盖/跳过/取消本批，批次“应用到全部”）、历史与 `transfer_tasks_v1` 持久化及重启恢复为 failed
  - 上传预计算/下载边写边验 SHA-256（原生 `cryptoFramework.Md` 增量哈希+让出事件循环，支持 100MB 大文件不阻塞 UI）；下载 `.part` 临时文件与原子提交
  - 标题栏 `[上传]`（来源弹层：文件多选 / 照片或视频多选）与 `[下载]`；设备页标题栏 `[传输·N]` 角标
- **远程文件选择、系统分享与保存**
  - `RemotePickPage` 只读选择器：允许根目录/多根选择、面包屑、多选累积、游标分页加载、空/错误/设备离线态与重试
  - 下载沙箱 `files/downloads/<deviceId>/`；历史完成卡片 `[保存到文件管理]`（DocumentViewPicker.save + 流式写入），失败保留沙箱并显示 `[分享/导出]`（Share Kit）兜底
  - 系统分享接收（`sendData` + `general.object` 等 skills）→ 选择设备模式 → 入队上传；应用内文件/相册上传；清理设置页 PoC 临时入口与 PoC 路由
- **关于页与检查更新**
  - `AboutPage`：运行时读取 `versionName/versionCode`、应用介绍、开发者 `Lobing`、GitHub 主页/仓库链接（系统浏览器，失败复制链接兜底）、隐私说明、页脚
  - `UpdateService`：GitHub Releases latest 请求（无凭据、`User-Agent: OpenCodeHarmony/<version>`、8 秒超时）、SemVer 解析比较（前导 v/V、`-`/`+` 后缀忽略）、五状态（idle/checking/up-to-date/update-available/error）、错误分类（网络/超时/限频/服务端/404/格式/未知）、`update_check_cache_v1` 缓存（不缓存 error，失败保留旧缓存摘要）
- **测试与验收**
  - 应用宿主单测 182 条（127 基线 + 21 设备配对 + 22 传输 + 12 更新检查）；Bridge 契约/安全测试 20 条；新增 `docs/ACCEPTANCE_V1.1.md`、`docs/RELEASE_V1.1.md`

### Changed

- Bridge 默认允许根目录映射调整为 `downloads` → `<dataDir>/files`，使上传 `dir=Downloads` 与协议示例落盘 `<dataDir>/files/Downloads` 一致
- Bridge 结构化日志与交互控制台输出分离（二维码/配对码仅控制台）；`pairing_failed`/`auth_failed` 日志仅记录归一化 `reason`
- `ServerConfigPage` 底部新增“关于 OpenCode Harmony”入口；移除临时 PoC 入口
- Sprint 1 PoC 调试页面/服务标记 `DEBUG-ONLY` 且不注册路由（不进入发布包 `modules.abc`）

### Fixed

- 100MB 上传时纯 JS 同步 SHA-256 阻塞主线程导致系统回收应用：`LocalTransferFileStore` 改用原生增量哈希并在分块间让出事件循环
- 关于页检查更新失败时旧缓存摘要误按 tag 非空显示“有新版本”：改为按缓存 `compareResult` 区分“已是最新/有新版本”
- 设备列表 ForEach 键只含设备 ID 导致状态/选中不刷新；改为包含状态、名称、最近连接与选中态
- 设备类型行 `$r()` 与字符串拼接显示 `[object Object]`；改为带占位符的资源键

### Verification

- `scripts/test.ps1` 182/182；Bridge `node --test bridge/test/info.test.ts bridge/test/pairing.test.ts bridge/test/fs_transfers.test.ts` 20/20
- 真机 nova 14 Ultra / OpenHarmony 7.0.0.111 联调：100MB 上传/下载、20 文件批量上传/下载、断网重试续传（`.part` 3.6MB 续传完成）、SHA-256 一致；安全专项 38 用例通过且 `bridge/data/server.log` 凭据 0 命中；关于页 5 场景（真机 + 宿主单测）通过；v1.0.0 核心回归通过（配置/项目/会话/聊天/SSE 自动重连/Markdown）
- `scripts/build.ps1 -Mode release -Clean` 通过并已安装真机启动验证

## [1.0.0] - 2026-12-20

M5 安全、体验与发布：SSE 断线自动重连、错误分类与全局 UI 打磨完成，通过真机回归与 30 分钟连续稳定性验收，发布 v1.0.0。

### Added

- **M5 SSE 断线自动重连与指数退避**
  - `network/ReconnectBackoff`：默认退避 1s/2s/4s/8s/16s/30s 封顶，连接收到数据后重置；
    408/429/5xx 与网络类错误可重试，400/401/403/404/Config 不重连
  - `EventStreamClient`：断开/异常后自动按退避重连，`stop()` 取消定时器；
    `ChatPage` 显示“正在自动重连（第 %s 次，间隔 %s 秒）…”，重连成功回读消息并清除残留错误提示
  - 真机验证：断开服务端后依次显示第 1 次（1 秒）、第 2 次（2 秒）、第 3 次（4 秒）；服务端恢复后自动连回“实时连接已建立”
  - 本地单元测试 115 → 121（新增退避序列与可重试分类用例）
- **M5 错误分类与提示细化**
  - `OpenCodeError` 新增 `Forbidden`（403）/ `Conflict`（409）/ `RateLimited`（429）/ `ServerUnavailable`（502–504）；
    解析非 2xx 响应体 `{_tag,message}` 并经 `serverDetailOf` 在错误卡片中展示服务端信息（截断 200 字）
  - `HealthCheckService`、`ErrorMessages`、`ReconnectBackoff` 与各页面同步新分类与详情；
    `ServerConfigPage` 移除已废弃的 `getContext` 调用
- **M5 全局 UI 打磨**
  - 设计令牌改为中性灰画布 + 纯白表面 + 单一主色，新增 `surface_muted`、`text_tertiary`、`error_background`、
    `success_background`、`warning_text/background`、`on_accent_text` 及对应暗色值
  - 重构项目列表、会话列表、新建会话、服务器设置与聊天页：统一 8pt 间距、16 圆角卡片 / 12 圆角按钮与输入框、
    连接状态点、错误/重试/完成提示卡片、工具卡片与输入区；Markdown 样式同步并完成真机截图检查
  - 真机验证：403/409/429 错误卡片与服务端详情正确展示，重试恢复正常；各页面截图目视检查通过
  - 本地单元测试 121 → 124（新增状态码分类、错误体解析、健康检查详情与退避可重试用例）
- **M5 发布验收**
  - `codelinter` 全量检查清零（0 缺陷）
  - Nova 真机回归通过：冷启动恢复选中项目与会话、生成中强杀后重启回读完整回复、锁屏解锁后 SSE 自动重连、Wi-Fi 切换后自动重连并恢复收发
  - 30 分钟连续稳定性验收通过：72 轮消息全部完成、12 次断流重连与 4 次页面切换全部成功，0 崩溃、0 凭据日志泄漏，内存 158–176 MiB

## [0.5.0] - 2026-12-20

M4 AI 聊天与实时通信：SSE 流式订阅、消息发送、逐字输出、Markdown/代码块与工具/错误/完成状态展示。

### Added

- **M4 AI 聊天与实时通信**
  - `network/SseParser`：增量 SSE 分帧（`\n` / `\r\n` / `\r`、多行 `data:`、注释心跳、跨 chunk 边界）
  - `network/EventStreamClient`：`requestInStream` + `dataReceive`，UTF-8 增量解码（`decodeToString`），
    `readTimeout: 0` 长连接；`stop()` 后不再回调；HTTP 状态/传输错误归类为 `OpenCodeError`
  - `services/ChatService`：`GET /api/session/{id}/message?order=desc&limit=50`（反转为时间顺序）、
    `POST /api/session/{id}/prompt`、`GET /api/event` 订阅；`models/ServerEvent` 与 prompt 响应类型
  - `pages/ChatPage`：从会话列表点击会话进入；历史消息 + 流式气泡，`session.text.started/delta/ended` 驱动逐字更新；
    `session.execution.*` 结束并回读消息；断流显示错误与“重连”，不卡在“生成中”；列表自动滚到底部
  - **Markdown 与代码块渲染** `components/MarkdownView.ets`、`resources/rawfile/markdown/`
    - ArkWeb 加载本地 rawfile 页面 + 本地打包 markdown-it 14.1.0（MIT，`html:false`），CSP 仅允许本地资源（`img-src data:`）
    - 代码块带语言标签、横向滚动与复制按钮（`javaScriptProxy` → 剪贴板 + Toast）；链接经桥接交系统浏览器打开
    - JS 回传 `scrollHeight` 驱动 Web 高度自适应，高度变化后自动滚动到底；暗色模式 CSS 适配
    - 流式期间保持原生文本气泡，执行结束后刷新为 Markdown 气泡
  - **工具/错误/完成状态展示**：`session.tool.input.started/called/success/failed` 驱动工具卡片，历史消息 tool part 同样呈现；
    完成摘要（回复已完成、结束原因警告、输入/输出 tokens）；`session.step.failed/retry.scheduled` 重试提示；
    `session.execution.failed` 展示类型/HTTP 状态/重试建议/响应体；`session.execution.interrupted` 区分
    user/shutdown/superseded/inactivity 中断原因
  - 真机验证：同一回复分次快照 276 → 490 → 670 → 690 字增长（SSE 41 个 delta，跨度 5.8 秒）；
    生成中途停止服务端后显示连接错误与“重连”，重启服务后恢复“实时连接已建立”；工具成功/失败卡片、
    完成摘要、中断提示、Markdown 标题/粗斜体/列表/表格/代码块与复制按钮均验证通过
  - 本地单元测试 92 → 115（新增 SSE 解析、事件解析、ChatService、工具 part 用例）

## [0.4.0] - 2026-12-20

M3 项目与会话管理：项目列表、会话列表、新建会话与选中态持久化恢复。

### Added

- **M3 项目与会话管理**
  - `models/`：`Project`、`Session`、`Message` 类型，字段按 `GET /openapi.json` 定义
  - `services/`：`ProjectService`（`GET /api/project`）、`SessionService`（`GET /api/session?project=…&limit=50&order=desc`、`GET /api/session/{sessionID}`、`POST /api/session`）
  - `store/`：`AppState` 跨页面保存当前项目/会话；`AppStateStore` 把选中项目与会话 ID 经 preferences 持久化，重启后校验并恢复
  - 选中态边界：列表只取最新 50 条，超出范围的已选会话通过 `GET /api/session/{sessionID}` 校验，仅 404 才清除选中项，查询失败时保守保留
  - 页面：入口改为 `pages/HomePage` 的 `Navigation` 单栈，`ProjectListPage` → `SessionListPage` → `NewSessionPage`；`ServerConfigPage` 改为设置目的地，连接成功后可直接返回项目列表
  - 真机验证：新建会话后完全杀掉 App 再进入，自动回到会话列表且选中态正确恢复
  - 本地单元测试 61 → 92（新增模型、项目/会话服务、选中态存储、旧会话校验用例）

## [0.3.0] - 2026-12-20

M2 Linux Server 兼容测试：同一客户端零改动连接 Windows 与银河麒麟上的 OpenCode 2.6.4。

### Added

- **M2 Linux Server 兼容测试** `docs/LINUX_COMPAT.md`
  - 银河麒麟桌面 V10 SP1（`KYLIN_RELEASE_ID=2503`，aarch64）上使用现有 OpenCode 2.6.4 完成联调；
    同一 HAP 真机连接成功（F03，含杀进程冷启动自动重连）
  - Windows 与麒麟端 `GET /openapi.json` SHA-256 完全一致；F04–F06（项目列表、会话列表、创建会话）
    响应结构对照一致，仅路径/ID/时间戳等环境值不同；客户端零代码改动
- 新增 `OpenCodeErrorKind.InvalidRequest`：按 `/openapi.json` 将 HTTP 400 `InvalidRequestError` 单独归类，
  配置页显示“请求无效（400）”提示，不再归入通用服务端错误

### Changed

- 复核 `GET /openapi.json` 全量 schema 与 `@opencode/protocol@2.6.4` 类型定义：
  `ServerInfo` 补齐为完整响应结构（必填 `version`/`pid`/`urls`/`paths`，可选 `hostname`/`capabilities`），
  健康检查仍只依赖 `version`；错误响应结构 `{_tag, message}` 与现有分类一致
  （`httpApiStatus`：401 `UnauthorizedError` → 认证失败，400 `InvalidRequestError` → `InvalidRequest`，
  404 → 接口不存在；`/api/info` 规范本身只声明 200/400/401）

## [0.2.0] - 2026-12-19

M1 连接 Windows OpenCode Server：网络层、服务器配置页、凭据安全存储、健康检查。

### Added

- **M1-5 健康检查** `entry/src/main/ets/services/HealthCheckService.ets`、`entry/src/main/ets/models/ServerInfo.ets`
  - 通过 `OpenCodeClient` 请求 `GET /api/info`，连接与读取超时各 5 秒；响应只依赖已实测的 `version` 字段
  - 结果分类：成功显示“已连接 · v2.6.4”；401、无法连接、超时、明文被拦截/配置错误、
    404、其他服务端错误、响应格式异常、未知错误各自显示不同提示
  - 配置页冷启动读取到已保存配置后自动检查；按钮改为“保存并测试连接”；输入变化会清除旧状态
  - 本地单元测试 52 → 59（新增 7 个 `HealthCheckService` 用例）
  - 注：验证时本机 OpenCode Server 未运行，未重新拉取 `/openapi.json`；完整响应结构已后续通过官方 OpenAPI
    规范与 `@opencode/protocol@2.6.4` 复核（见 0.3.0）
- **M1-4 凭据安全存储** `entry/src/main/ets/storage/`
  - `CredentialStore`：密码存入 Asset Store Kit（别名 `opencode_server_password`，
    `DEVICE_FIRST_UNLOCKED`）；重复保存命中“已存在”(24000003) 时改走 `asset.update`
  - `ServerPreferences`：地址与端口（默认 4096）存入 preferences，写入后 `flush()`
  - `ServerConfigStore`：编排两个后端；后端用接口注入，可脱离设备做宿主机单测
  - 配置页启动时恢复已保存配置（密码默认密文显示）；按钮改为“保存配置”，
    分别提示保存中 / 已保存 / 保存失败 / 读取失败
  - 本地单元测试 45 → 52（新增 7 个 `ServerConfigStore` 用例）
- **M1-3 服务器配置页** `entry/src/main/ets/pages/ServerConfigPage.ets`（替代模板 `Index.ets` 成为启动页）
  - 电脑 IP / 端口（默认 4096）/ 密码表单，输入即校验：空值、非法 IPv4、IPv6、`http://` 前缀、
    把端口写进 IP 各自给出对应提示；点“检查配置”显示整体结果
  - `ServerAddress.ets` 新增 `isValidIpv4`、`validateAddress`、`validatePortText`、
    `validatePassword`、`validateServerConfig` 纯函数，页面只做提示文案映射
  - 页面文案全部走 `string.json`，配色提供深色模式覆盖；密码框默认隐藏并带明文切换图标
  - 本地单元测试 36 → 45（新增 IPv4 与表单校验用例）
- **M1-1 网络层骨架** `entry/src/main/ets/network/`
  - `OpenCodeClient`：地址归一化 + Basic Auth + 超时 + 错误分类，提供 `getJson` / `postJson`
  - `BasicAuth`：用户名固定 `opencode`，凭据按 UTF-8 编码后再 Base64（支持中文/emoji 密码）
  - `ServerAddress`：接受 `ip`、`ip:port`、`http://ip:port/` 三种写法，统一成 `http://host:port`
  - `OpenCodeError`：把 HTTP 状态与 `@ohos.net.http` 错误码映射成稳定类别（超时/连接/401/协议/配置）
- **M1-2 明文 HTTP 策略**：`network_config.json` + `module.json5` 中
  `ohos.net.network_security_config` metadata 注册；`2300997 Cleartext traffic not permitted`
  归类为配置错误
- `utils/utf8.ets`、`utils/base64.ets`：不依赖平台模块的编码实现，使鉴权路径可在宿主机单测
- 36 个本地单元测试（`entry/src/test/Network.test.ets`）：多字节密码、Base64 填充、地址归一化、错误分类
- `scripts/test.ps1`：运行单测并读取结果文件判定成败（`hvigor` 编译通过不等于用例通过）
- `ohos.permission.INTERNET` 权限及其 `$string:permission_internet_reason`

### Changed

- 服务端目标版本由 OpenCode `2.4.2` 升级到 `2.6.4`（实测 `/api/info` 返回 `version: 2.6.4`，Basic Auth 行为不变）
- OpenAPI 规范地址在 2.6.x 由 `GET /doc` 改为 `GET /openapi.json`（`/doc` 现返回 Web UI HTML）；`GET /api/session` 返回分页结构 `{ data, cursor }`
- 更正一个此前写进 `AGENTS.md` 的错误前提：`@ohos.net.http` 的明文 HTTP 在 HarmonyOS 7.0 / API 26
  上**默认放行**（实测：无任何配置时请求返回 401）。`network_config.json` 仍然保留，
  目的是把策略写明而不是依赖默认值；其生效性用"设为 false 后请求被 2300997 拦截"验证。

## [0.1.0] - 2026-11-28

M0 工程初始化与真机运行。

### Added

- DevEco Studio 26.0.0.851 生成的 Empty Ability 工程骨架（Stage 模型 / ArkTS / ArkUI）
- 应用标识：`bundleName = com.lobing.opencodeharmony`，`vendor = Lobing`
- SDK 基线：`compileSdkVersion` / `targetSdkVersion` / `compatibleSdkVersion` 全部为 `26.0.0`（HarmonyOS 7.0 / API 26）
- 版本基线：`versionName 0.1.0`，`versionCode 10000`
- 文档体系：`README.md`、`AGENTS.md`、`docs/WORKFLOW.md`、`docs/CONVENTIONS.md`、`CHANGELOG.md`
- 构建脚本 `scripts/build.ps1`，签名配置的本地保存/恢复脚本 `scripts/signing.ps1`

### Security

- 签名配置、证书与密码不进入版本库；仓库中的 `build-profile.json5` 不包含 `signingConfigs`

[Unreleased]: https://github.com/Lobing11/opencode-harmony/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v1.0.0
[0.5.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.5.0
[0.4.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.4.0
[0.3.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.3.0
[0.2.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.2.0
[0.1.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.1.0
