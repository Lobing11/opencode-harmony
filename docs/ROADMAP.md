# 下一阶段路线图与执行工作流（V1.1 → V2.0）

> 基线版本：`v1.0.0`（2026-12-20 已发布）  
> 当前阶段：`V1.1` 已发布（`v1.1.0`，2026-12-20；GitHub Release 已上线）；下一阶段 `V1.2`（SSH 终端与远程文件浏览）  
> 推进方式：**进度不固定，随时可继续推进**；排期数字仅作为工作量估算基线，不是截止日期。  
> 本文是 V1.1 起的执行主文档。新开对话继续开发前，先读本文 §4 任务板、§8 接力工作流与 §9 进度日志。

---

## 0. 已确认决策与边界（2026-12-20）

| 编号 | 决策 | 说明 |
|---|---|---|
| D1 | **接受 PC Bridge 伴随服务** | 手机端不直接引入 SSH 原生库；在电脑侧新增 OpenCode Harmony Bridge，负责设备配对、文件服务、传输中继与 SSH/SFTP 连接 Linux。OpenCode Server 保持独立兼容。V1.1 Bridge 先支持 Windows 11 运行（Linux 先作为 SSH/SFTP 目标，由 PC Bridge 连接）。 |
| D2 | **排期 6/6/8/10 周作为估算基线** | V1.1 / V1.2 / V1.3 / V2.0 的周期仅用于估算工作量。实际进度不固定，按 §4 任务板逐项推进；不因日期压力跳过验收标准。 |
| D3 | **Linux 第一版支持银河麒麟** | 第一版 Linux 目标仅支持银河麒麟桌面 V10 SP1（2503，aarch64，现有测试机）。Ubuntu、Debian、macOS 等不在 V1.x 首版必选范围，待麒麟验证通过后再评估扩展。 |
| D4 | **鸿蒙能力先调研开放示例** | 文件选择、分享、保存、传输等实现前，优先到“鸿蒙代码工坊”及华为/OpenHarmony 官方示例中检索可参考的组件与代码；只使用许可证兼容的参考实现，按本机 API 26 SDK 实测并记录来源与结论。 |
| D5 | **新增“关于”页面（V1.1）** | 应用内新增关于页：软件介绍、开发者介绍、GitHub 仓库链接、检查更新。详细规格见 §5.6，任务板见 §4 Sprint 2。 |
| D6 | **保持 v1.0.0 不回归** | 现有 OpenCode 配置/认证、项目/会话、聊天、SSE 自动重连、Markdown、安全存储、UI 与单测基线（124 条）在后续版本保持通过。 |
| D7 | **安全默认开启** | 配对认证、传输加密/校验、路径沙箱、删除确认与回收站、日志脱敏从 V1.1 开始作为硬性要求，不后置。 |
| D8 | **Bridge 语言选定 Node.js + TypeScript（零第三方运行时依赖）** | V1.1-06 选型 PoC：本机 Go 未安装（安装工具链需额外系统依赖与用户批准），DevEco 自带 Node 24.14.1 与系统 Node 26.13.1 可直接原生运行 TypeScript；骨架零依赖、起服 286ms、RSS ≈65MB。V1.2 若需 SSH/SFTP 依赖（如 `ssh2`）再评审并锁定版本/许可证。 |

**默认架构结论**：手机 ↔ PC Bridge（HTTPS/WSS/分片 HTTP）→ PC 本地文件 / SSH/SFTP → 银河麒麟 Linux。Bridge 语言在 Sprint 1 PoC 中二选一：优先 Go（单二进制、Windows 服务/Linux systemd 友好、SSH/SFTP 库成熟），或 Node/TypeScript（团队栈统一）；选定后写入 §0 决策记录。

---

## 1. 下一阶段开发目标

### 1.1 业务目标

| 维度 | 目标 | 建议衡量指标（需结合现状校准） |
|---|---|---|
| 用户价值 | 手机从“看 AI 回复”升级为可实际管理电脑与银河麒麟设备的随身工具 | 周活跃“完成一次终端/文件/传输操作”的用户数（北极星指标） |
| 使用频率 | 从偶尔查看变为日常工具 | 周活跃用户人均操作次数 ≥ 10；7 日留存提升 ≥ 10 个百分点 |
| 用户覆盖 | 覆盖开发者、运维、学生及轻度 Linux 用户 | 新用户完成至少一次设备配对占比 ≥ 60% |
| 生态与口碑 | 开源项目形成持续迭代与外部贡献 | Release 下载量、Issue 响应时长、外部贡献者数量 |
| 商业化预留 | V2.0 预留 Pro 能力边界（多设备管理、审计导出、高级安全） | 暂不设收入目标，P2 再评估 |

### 1.2 产品目标

1. **一个应用管理多类设备**：统一设备列表，支持 OpenCode 电脑、Bridge 电脑、银河麒麟 Linux 主机三种形态。
2. **三步内完成核心操作**：
   - 从系统文件管理/相册分享文件到本应用 → 选择设备 → 开始传输。
   - 打开设备 → 浏览目录 → 下载或预览文件。
   - 打开终端 → 连接会话 → 执行命令。
3. **传输体验生产可用**：队列、进度、速度、剩余时间、暂停/取消、失败重试、断点续传、SHA-256 校验、冲突策略、批量操作、历史记录。
4. **安全默认开启**：设备配对认证、传输加密、凭据不落明文日志、路径访问限制在允许目录内、删除需要二次确认并可恢复。
5. **系统能力自然融入**：接入鸿蒙文件选择器、系统分享/打开方式、保存到文件管理；跨设备协同能力经 PoC 后决定，无法使用的系统入口用分享面板兜底。
6. **应用可自我说明**：关于页提供软件与开发者介绍、GitHub 仓库链接和检查更新入口，用户可自助获取版本信息与新版说明。
7. **现有 AI 体验不回归**：OpenCode 会话、SSE 自动重连、Markdown 渲染与 30 分钟稳定性基线继续保持。

### 1.3 技术目标

- 建立稳定的 **Bridge 协议**：HTTPS REST + 长连接（WSS 或 SSE 兜底）+ 分片续传接口，协议版本化、向后兼容。
- 抽象 **FileProvider**：手机本地文件、PC 本地文件、银河麒麟 SFTP 文件统一模型与权限边界。
- 建立 **传输状态机与任务持久化**：应用被杀、网络切换、锁屏后未完成任务可恢复（V1.1 做基础，V1.3 做跨重启完整恢复）。
- 建立 **SSH/SFTP 连接底座**：密码/密钥认证、主机指纹校验、PTY 终端、重连与多会话。
- 复用并扩展安全能力：Asset Store Kit / HUKS 保存 token 与密钥；TLS 证书固定或应用层端到端加密。
- 补齐可观测性：结构化日志、敏感信息脱敏、崩溃监控方案、诊断包导出。
- 关于页的版本检查逻辑独立为可单测服务，避免把网络请求写进 UI 页面（遵守 AGENTS.md 分层不变式）。

### 1.4 质量目标

| 指标 | 目标 |
|---|---|
| P0/P1 崩溃 | 0 个未解决 |
| 崩溃率（崩溃会话占比） | ≤ 0.5% |
| 文件传输成功率 | ≥ 99.5%（LAN 正常网络） |
| 断点续传恢复成功率 | ≥ 98%（V1.3 完整指标；V1.1 基础重试续传通过） |
| 终端断线重连 | 网络恢复后 ≤ 5 秒恢复可用会话 |
| 核心纯逻辑单测覆盖 | 传输状态机、路径校验、协议解析、更新检查逻辑覆盖率 ≥ 80% |
| 安全门禁 | 路径穿越、symlink 逃逸、越权访问、错误 token、凭据日志泄漏测试全部通过 |
| 稳定性 | 延续 v1.0.0：30 分钟连续使用 0 崩溃、0 凭据日志泄漏；新增 100MB 大文件/20 文件批量传输验收（V1.1），1GB/1000 文件批量验收（V1.3） |

---

## 2. 功能范围：P0 / P1 / P2

| 优先级 | 功能模块 | 功能点 | 目标版本 |
|---|---|---|---|
| **P0** | 设备与配对 | Bridge 设备发现/手动添加、二维码或 6 位配对码、设备列表与重命名、token 安全存储 | V1.1 |
| **P0** | 手机 ↔ 电脑传输 | 文件选择、上传/下载、进度、取消、失败重试、基础断点续传、SHA-256 校验、同名冲突处理、传输队列与历史 | V1.1 |
| **P0** | 鸿蒙系统入口 | Document/Photo Picker 选文件、保存到文件管理、系统分享“发送到本应用”、应用内分享出口 | V1.1 |
| **P0** | 关于与更新 | 软件介绍、开发者介绍、GitHub 仓库链接、检查更新（GitHub Releases 最新版 + 打开 Release 页） | V1.1 |
| **P0** | SSH 终端 | 通过 Bridge 连接银河麒麟，密码/密钥登录、主机指纹确认、命令交互、窗口调整、断线重连、单/多会话 | V1.2 |
| **P0** | 远程文件浏览 | 浏览 PC 与银河麒麟目录、面包屑、排序、文件大小/时间、下载/上传、权限根限制 | V1.2 |
| **P0** | 本机文件 | 浏览应用沙箱与选中的本机文件，选择后发送到已配对设备 | V1.1–V1.2 |
| **P0** | 安全底线 | TLS/加密、凭据与密钥安全存储、路径沙箱、防路径穿越、删除二次确认、日志脱敏 | V1.1–V1.2 |
| **P1** | 完整传输体验 | 后台传输与进度通知、跨重启续传、批量文件/文件夹传输、暂停/继续、并发控制、速度/ETA、冲突批量策略 | V1.3 |
| **P1** | 跨端中转 | 手机 ↔ 银河麒麟（经电脑中转）、电脑 ↔ 银河麒麟由手机发起、中转进度与校验 | V1.3 |
| **P1** | 文件管理增强 | 文本/图片/PDF 预览、重命名、新建文件夹、删除到回收站/恢复、搜索 | V1.3 |
| **P1** | 终端增强 | 多标签页、命令历史、复制粘贴、字号/主题、连接配置管理、快捷键栏 | V1.3 |
| **P1** | 密钥与审计 | known_hosts 管理、密钥导入/生成、指纹告警、设备解绑、操作审计日志 | V1.3 |
| **P1** | 工程与发布 | 内测通道、崩溃监控（可选授权）、诊断日志导出、多设备测试矩阵、文档/帮助 | V1.1–V1.3 |
| **P2** | 统一工作台 | 项目维度整合 AI 会话、终端、文件浏览；一键“发送文件到 AI 会话”/引用项目文件 | V2.0 |
| **P2** | 鸿蒙分布式增强 | 系统级跨设备分享/接续、平板与折叠屏自适应、快捷服务卡片/快捷指令、生物认证解锁 | V2.0 |
| **P2** | 协议扩展 | 直连 SSH（不经 Bridge）、SCP/WebDAV/SMB、目录同步/选择性同步、端口转发/隧道 | V2.0+ |
| **P2** | 团队与高级能力 | 多用户/共享设备、审计导出、策略限制、终端会话录制（可选） | V2.0+ |

---

## 3. 升级路线图：V1.1 → V1.2 → V1.3 → V2.0

### 3.1 总览

| 版本 | 主题 | 估算基线 | 关键交付 |
|---|---|---|---|
| **V1.1** | 设备与传输底座 | 6 周（3 个 Sprint） | Bridge MVP、配对、手机↔电脑传输、鸿蒙文件系统入口、关于页与更新检查 |
| **V1.2** | 终端与文件浏览 | 6 周（3 个 Sprint） | 银河麒麟 SSH 终端、PC/Linux 文件浏览、下载上传、主机指纹校验 |
| **V1.3** | 跨端中转与完整文件管理 | 8 周（4 个 Sprint） | 手机↔银河麒麟经电脑中转、电脑↔银河麒麟传输、后台/续传、预览、密钥与审计 |
| **V2.0** | 跨端 AI 协作工作台 | 8–10 周（4–5 个 Sprint） | 项目工作台、AI+文件+终端联动、鸿蒙多设备体验、可扩展协议 |

### 3.2 V1.1 设备与传输底座

**功能范围**：Bridge MVP（Windows 11）；设备配对与 token；手机↔电脑文件传输；系统文件选择/分享/保存；关于页与检查更新；安全底线。

**验收标准**
- 可通过二维码/6 位配对码添加电脑设备，错误/过期配对码明确拒绝。
- 100MB 单文件与 20 文件批量传输成功，SHA-256 一致；断网后重试可续传。
- 系统文件管理/相册可分享到本应用并选择设备发送；收到文件可保存到系统文件管理。
- 关于页显示版本/介绍/开发者/GitHub 链接；检查更新能区分“已是最新/有新版本/检查失败”，并可打开 Release 页面。
- 路径穿越、越权访问、日志泄漏用例全部通过；无明文密码/Authorization 日志。
- v1.0.0 既有功能与单测 124 条不回归。

**主要风险**
- 鸿蒙后台任务/长时传输限制 → Sprint 1 PoC 实测，必要时前台持续传输 + 可恢复队列。
- 鸿蒙分享接收/文件选择 URI 权限与预期不一致 → 尽早 PoC，保留应用内文件选择兜底。
- Windows 防火墙/局域网发现失败 → 手动 IP + 二维码兜底，文档给出放行指引。
- 大文件内存占用 → 全链路流式读写，禁止整文件读入内存。
- GitHub API 在部分网络下不可达或限频 → 8 秒超时、本地缓存、错误提示与浏览器打开 Release 页兜底。

### 3.3 V1.2 终端与文件浏览

**功能范围**
- Bridge 接入 SSH/SFTP：银河麒麟主机管理、密码/密钥认证、主机指纹 TOFU 与变更告警。
- 终端页：ArkWeb + 本地 xterm.js，交互输入输出、PTY resize、复制粘贴、断线重连、多会话管理。
- 文件浏览页：统一 PC / 银河麒麟 / 本机文件视图，目录列表、面包屑、排序、下载/上传、权限根限制。
- 文件预览：文本、图片基础预览（PDF 可在 V1.3 补齐）。

**验收标准**
- 能连接银河麒麟桌面 V10 SP1（aarch64）并执行 `ls`、`top`、`vim` 等交互命令；窗口 resize 正确；断开后 ≤ 5 秒恢复连接。
- 主机密钥首次确认、后续变更告警；错误密码/无权限/主机不可达提示可读。
- 可浏览 1000+ 条目目录，内存与滚动流畅；下载/上传 SFTP 文件校验一致；无法访问配置根目录之外路径。
- 终端与文件浏览通过真机 + Windows 11 + 银河麒麟联调。

**主要风险**
- 终端渲染性能、中文输入法、特殊按键 → 尽早做 xterm.js 真机 PoC。
- SSH 密钥/主机密钥管理复杂 → 密钥默认保存在 Bridge，手机仅管理授权，不导出私钥。
- 直接 SSH 与 Bridge SSH 路线选择 → V1.2 统一走 Bridge，客户端不引入原生 SSH 依赖。
- Linux 发行版差异 → 本版本仅验收银河麒麟 V10 SP1；其他发行版仅记录兼容性备注，不纳入验收。

### 3.4 V1.3 跨端中转与完整文件管理

**功能范围**
- 手机 ↔ 银河麒麟（经电脑中转）、电脑 ↔ 银河麒麟（手机发起）传输，支持流式中转与两段续传。
- 传输中心增强：后台通知、跨重启续传、批量冲突策略、并发数、速度/ETA、历史记录、重试策略。
- 文件管理增强：重命名、新建目录、删除到回收站/恢复、预览、搜索。
- 安全与审计：known_hosts 管理、密钥导入/生成、设备解绑、审计日志、端到端校验、可选应用锁。

**验收标准**
- 手机 ↔ 银河麒麟经 Bridge 中转 1GB 文件成功，断网/切后台后恢复，完成后两端 SHA-256 一致。
- 电脑 ↔ 银河麒麟传输由手机发起并可视化；中转可取消、失败可重试。
- 删除文件必须二次确认且默认进回收站；越权与路径穿越测试通过。
- 审计日志可按设备、时间查询，不包含密码/密钥/文件内容。

**主要风险**
- 中转双倍带宽与背压、内存控制 → 流式转发、限速与并发上限。
- 两端文件系统差异（大小写、符号链接、长文件名）→ 统一策略并在测试矩阵覆盖。
- 跨重启断点续传状态一致性 → 持久化任务元数据与分片校验。

### 3.5 V2.0 跨端 AI 协作工作台

**功能范围**
- 项目工作台：同一项目的 OpenCode 会话、终端、文件浏览关联到统一页面。
- 跨端引用：文件/目录发送到 AI 会话，终端输出/文件摘要一键引用。
- 鸿蒙多设备体验：系统分享/接续能力增强、平板分栏、快捷服务卡片/快捷指令、生物认证解锁。
- 扩展协议：直连 SSH 评估落地、端口转发/隧道、SCP/WebDAV/同步目录等按需求取舍。

**验收标准**
- 完成完整链路：手机上查看银河麒麟项目文件 → 打开终端执行命令 → 将结果文件传回手机 → 发送到 AI 会话并获得回复。
- 手机、平板、电脑、Linux 多设备切换无状态丢失；大屏布局正常。
- 新增协议以适配层/插件接入，不破坏 V1.x 已有 API 与数据。

**主要风险**
- 范围膨胀 → 按“项目工作台”场景收敛，不做桌面级 IDE。
- OpenCode `/api` 为实验性接口 → 协议适配层隔离，升级前重新核对 `/openapi.json`。
- 系统分布式能力开放度不确定 → PoC 先行，所有系统入口必须有应用内兜底。

---

## 4. V1.1 六周任务板（冻结）

> 状态图例：`[ ]` 未开始 / `[~]` 进行中 / `[x]` 已完成 / `[!]` 阻塞（在行尾注明原因与所需决策）。  
> 排期是工作量估算基线，不是截止日期；**任务板勾选状态是进度的唯一事实来源**。完成任务必须附验证证据（构建/单测/真机结果），未验证不得勾选。

### Sprint 1（第 1–2 周）PoC、决策与 Bridge 底座

- [x] **V1.1-01** 产品 PRD 与交互流程冻结：设备列表、配对、传输中心、关于页、更新检查（产出：流程说明/线框，P0 无待决问题）——见 `docs/PRD_V1.1.md`（2026-12-20 冻结，PRD-D1~D12）
- [x] **V1.1-02** 鸿蒙 PoC：Document/Photo Picker 选文件 → 流式复制到沙箱；100MB 大文件不 OOM；重启后 URI 权限（参考鸿蒙代码工坊/官方示例，记录来源与结论）——见 `docs/POC_V1.1.md`（2026-12-20 真机通过）
- [x] **V1.1-03** 鸿蒙 PoC：系统分享接收（文件管理/相册分享到本应用）与保存到文件管理——见 `docs/POC_V1.1.md`（2026-12-20 真机通过）
- [x] **V1.1-04** 鸿蒙 PoC：后台/锁屏传输、通知权限、保活边界与失败回退方案——见 `docs/POC_V1.1.md`（2026-12-20 真机通过；中途真机锁屏阻塞由用户解锁解除）
- [x] **V1.1-05** 鸿蒙 PoC：HTTP 流式上传/下载/取消、WebSocket、自签名 TLS/证书校验能力（不通过则评估应用层加密）——见 `docs/POC_V1.1.md`（2026-12-20 真机通过；自签名 TLS 通过 `caPath` 可行，无需应用层加密回退）
- [x] **V1.1-06** Bridge 技术选型 PoC（Go vs Node/TS）与最小服务骨架（Windows 11 可运行、健康检查接口）——见 `bridge/` 与 `docs/POC_V1.1.md`（2026-12-20 通过；选定 Node.js + TypeScript，D8）
- [x] **V1.1-07** Bridge 协议 v0.1 文档：配对/鉴权、文件 API、分片续传、错误码、版本化——见 `docs/BRIDGE_PROTOCOL.md`（2026-12-20 冻结）
- [x] **V1.1-08** Bridge 配对与安全：二维码/6 位配对码、token 签发/过期、TLS、日志脱敏——见 `bridge/` 与 `docs/POC_V1.1.md`（2026-12-20 Windows 11 + HTTPS 实测通过）
- [x] **V1.1-21** 接力执行自动化：Goal 模板 + 项目级 Hook 门禁（`.minimax/hooks.json`）——见 `docs/GOAL_TEMPLATE.md`（2026-12-20；按 §8.4 追加于 Sprint 1 末尾，编号不重排）

### Sprint 2（第 3–4 周）传输 MVP、系统入口与关于页

- [x] **V1.1-09** Bridge 文件 API：可访问根目录配置、路径沙箱、目录列表/stat、上传/下载、`.part` 临时文件原子提交——实现见 `bridge/src/fs.ts`、`bridge/src/transfers.ts` 与 `bridge/test/fs_transfers.test.ts`（2026-12-20 契约测试通过）
- [x] **V1.1-10** Bridge 传输引擎：分片/offset 续传、SHA-256 校验、冲突策略（询问/保留双方/覆盖/跳过）——实现见 `bridge/src/transfers.ts` 与 `bridge/test/fs_transfers.test.ts`（2026-12-20 契约测试通过）
- [x] **V1.1-11** 客户端设备管理页 + 配对流程 + token 存 Asset Store Kit——实现见 `entry/src/main/ets/pages/DeviceListPage.ets`、`PairingPage.ets`、`services/PairingFlow.ets`、`store/DeviceStore.ets`、`storage/{DevicePreferences,AssetDeviceTokenStore,BridgeCertStore}.ets` 与 `test/Device.test.ets`（2026-12-20 真机验证通过）
- [x] **V1.1-12** 客户端传输中心：队列、进度/速度/ETA、取消、重试、冲突弹窗、历史、任务状态基础持久化——实现见 `entry/src/main/ets/pages/TransferCenterPage.ets`、`services/TransferService.ets`、`services/TransferErrors.ets`、`services/TransferMetrics.ets`、`network/BridgeTransferClient.ets`、`storage/{TransferPreferences,LocalTransferFileStore}.ets`、`store/TransferRuntime.ets` 与 `test/Transfer.test.ets`（2026-12-20 单测+真机验证通过）
- [x] **V1.1-13** 客户端文件选择、系统分享接入、接收文件保存（按 PoC 结论实现，含兜底）——实现见 `pages/RemotePickPage.ets`、`network/BridgeFsClient.ets`、`services/ShareReceiveService.ets`、`HomePage.ets`、`DeviceListPage.ets`、`TransferCenterPage.ets`（2026-12-20 真机+单测验证通过）
- [x] **V1.1-14** 客户端关于页：应用信息/介绍、开发者介绍、GitHub 仓库链接、检查更新（GitHub Releases 最新版、SemVer 比较、超时/失败/缓存/打开 Release 页）——实现见 `pages/AboutPage.ets`、`services/UpdateService.ets`、`network/GitHubUpdateClient.ets`、`storage/UpdatePreferences.ets`、`ServerConfigPage` 入口与 `test/Update.test.ets`（2026-12-20 真机+单测验证通过）
- [x] **V1.1-15** 单测与协议契约测试：路径校验、传输状态机、更新检查逻辑、Bridge API 契约——复核见应用 `scripts/test.ps1` 182/182 与 Bridge `node --test` 20/20（2026-12-20 全过）

### Sprint 3（第 5–6 周）联调、验收与发布准备

- [x] **V1.1-16** 端到端联调：Windows 11 + Nova 真机，100MB 单文件与 20 文件批量上传/下载，断开重试续传、校验一致——结果见 `docs/ACCEPTANCE_V1.1.md`（2026-12-20 真机通过）
- [x] **V1.1-17** 安全专项：路径穿越/symlink/越权/错误 token/丢包/日志无凭据——结果见 `docs/ACCEPTANCE_V1.1.md`（2026-12-20 38/38 用例通过、日志扫描 0 命中）
- [x] **V1.1-18** 关于页验收：版本显示、开发者/仓库链接打开、检查更新成功/已是最新/失败/超时/缓存场景——结果见 `docs/ACCEPTANCE_V1.1.md`（2026-12-20 真机验收通过，超时/有新版本分支由宿主单测覆盖）
- [x] **V1.1-19** 回归 v1.0.0 核心：OpenCode 配置/项目/会话/聊天/SSE/Markdown，单测基线 124 条不回归——结果见 `docs/ACCEPTANCE_V1.1.md`（2026-12-20 真机通过，182/182 全过）
- [x] **V1.1-20** 文档与发布准备：README/CHANGELOG、v1.1 版本号与构建、GitHub Release 说明、内测分发与验收记录——见 `README.md`、`CHANGELOG.md`、`docs/RELEASE_V1.1.md`、`docs/ACCEPTANCE_V1.1.md`（2026-12-20 已发布 v1.1.0）

### V1.1 退出标准（Exit Criteria）

- [x] V1.1-01 至 V1.1-21 全部 `[x]`，或未完成项经用户确认移入下一版本并在 §9 记录原因
- [x] 构建通过；本地单测全部通过（≥124 且新增用例通过）
- [x] 真机验收记录完整（设备型号/系统版本/测试日期/结果）
- [x] 无 P0/P1 未解决缺陷；安全专项通过；文档与 CHANGELOG 更新
- [x] 版本发布仅在用户明确要求时执行，按 `docs/WORKFLOW.md` §7 发布清单执行（2026-12-20 经用户明确授权，v1.1.0 已发布）

---

## 5. 技术方案要点

### 5.1 总体架构

```text
┌──────────────── 手机（HarmonyOS ArkTS/ArkUI）────────────────┐
│ Project/Session/Chat（已有 OpenCode 功能）                    │
│ DevicePage / PairingPage / TransferCenterPage / AboutPage     │
│ TerminalPage / FileBrowserPage（V1.2+）                       │
│ DeviceService / TransferService / TerminalService / UpdateSvc │
│ Storage: Asset Store Kit、HUKS、preferences                  │
└───────────────┬───────────────────────────┬─────────────────┘
                │ HTTPS REST + WSS/SSE      │（V2.0 可选）直连 SSH
                ▼                           ▼
      ┌──────────────────────┐      ┌──────────────────────────┐
      │ PC Bridge（新）       │─────▶│ 银河麒麟 Linux（V1.2+）   │
      │ 配对/鉴权/TLS         │ SSH  │ OpenSSH / SFTP           │
      │ 本地文件/传输/任务队列 │ SFTP │                          │
      │ 审计/配置/回收站       │      └──────────────────────────┘
      └──────────┬───────────┘
                 │ 保持兼容
                 ▼
      OpenCode Server（现有 /api/*）
```

- 分层不变式继续遵守：**页面不直接发 HTTP**；所有网络请求走 `network/` 客户端或新增服务层；凭据/密钥只经 `storage/`；不记录密码与 Authorization。
- 建议默认端口：Bridge `4098`（可配置，避免与 OpenCode 4096 冲突）。
- 新增客户端模块建议：`pages/DeviceListPage`、`PairingPage`、`TransferCenterPage`、`AboutPage`（V1.1），`TerminalPage`、`FileBrowserPage`（V1.2）；`services/DeviceService`、`TransferService`、`UpdateService`（V1.1），`TerminalService`、`FileService`（V1.2）；`network/BridgeClient`。
- 所有新服务沿用“传输接口 + Fake 实现”的 host 单测模式（参考 `HealthCheckService` / `ChatService`）。

### 5.2 Bridge 伴随服务

- 运行平台：V1.1 先 Windows 11；提供启动脚本/服务安装说明，默认仅局域网监听，可配置端口、允许根目录、日志级别。
- 协议：HTTPS REST（控制面）+ WebSocket（终端/长任务；ArkTS WebSocket 不可用时用 SSE + POST 兜底）；文件传输使用分片 HTTP 接口。
- 安全：二维码/6 位配对码有有效期与一次性；配对后签发设备 token；TLS 自签名证书固定或应用层 AEAD（PoC 定）；日志脱敏。
- 建议端点（草案，最终以协议文档为准）：
  - `GET /api/v1/info`（版本/能力探测）
  - `POST /api/v1/pairing/start`、`POST /api/v1/pairing/verify`
  - `GET /api/v1/fs/list`、`GET /api/v1/fs/stat`
  - `POST /api/v1/transfers`、`PUT /api/v1/transfers/{id}/chunk`、`POST /api/v1/transfers/{id}/complete`、`DELETE /api/v1/transfers/{id}`
  - V1.2：`GET /api/v1/hosts`、`POST /api/v1/hosts`、`WS /api/v1/terminal/{sessionId}`、`GET /api/v1/sftp/list` 等
- 传输任务持久化与校验：`.part` 临时文件、偏移量续传、SHA-256 完整性校验、完成后原子重命名；并发与限速可配置。

### 5.3 Linux 终端连接（首版目标：银河麒麟）

- 连接方式：V1.1/V1.2 由 Bridge 用 SSH/SFTP 连接银河麒麟（密码/密钥认证、known_hosts TOFU、主机指纹变化告警）。
- 终端通道：控制面 REST，数据面 WebSocket 双向；PTY resize 同步；心跳与断线检测；重连后提示可能丢失的滚动缓冲。
- 客户端终端渲染：ArkWeb 加载本地 rawfile xterm.js（与现有 MarkdownView 方案一致），`javaScriptProxy` 双向桥接，CSP 仅允许本地资源；底部快捷键栏（Esc/Ctrl/Tab/方向键）。
- 银河麒麟验证项：OpenSSH 版本、shell（bash）、中文编码（UTF-8）、`vim/top` 交互、`~/.ssh` 密钥认证、SFTP 权限与符号链接行为。
- 安全：终端输入输出不写入普通日志；审计仅记录连接时间、主机、会话时长、退出码（不含命令内容）。

### 5.4 文件浏览

- 统一 `FileProvider` 接口：`list(path, cursor)`、`stat(path)`、`mkdir`、`rename`、`delete`、`openRead`、`openWrite`、`preview`。
- Provider：`LocalPhoneProvider`、`BridgeLocalProvider`（PC）、`SftpProvider`（银河麒麟，V1.2）。
- 路径安全：服务端对允许根目录做 canonical + realpath 校验，拒绝 `..`、符号链接逃逸、绝对路径注入；客户端只传相对路径/授权 root ID。
- 大目录分页/游标、排序在服务端完成、限制单页条数；文件列表不预加载内容。
- 预览：文本限制大小（建议 ≤512KB）、图片生成缩略图、PDF 按需加载（V1.3）；失败降级为下载/外部打开。

### 5.5 手机 ↔ 电脑 ↔ 银河麒麟互传

- 传输状态机：`queued → preparing → transferring → paused → verifying → completed / failed / canceled`。
- 分片续传：客户端携带已完成 offset 查询；服务端返回已确认 offset；V1.1 实现网络重试续传，V1.3 实现应用重启后的完整续传。
- 中转：手机 ↔ 银河麒麟由 Bridge 流式转发（SFTP 读 → HTTP 写 / 反向），避免整文件落盘；失败可重试并校验两端 SHA-256。
- 冲突策略：询问、保留双方（重命名）、覆盖、跳过，支持批量应用。
- 体验：约 500ms 进度节流、速度/ETA、失败原因分类、取消即时生效、任务历史与审计。

### 5.6 “关于”页面规格（V1.1 新增）

**入口**：`ServerConfigPage`（服务器设置页）增加“关于 OpenCode Harmony”入口，导航到新 `AboutPage`（HomePage 的 NavDestination 注册）。

**页面内容**
1. **应用信息**：图标、应用名、版本号（`versionName` + `versionCode`）、一句话简介与功能概述（OpenCode 客户端、跨端终端与文件协作）。
2. **开发者介绍**：开发者名称 `Lobing`、GitHub 主页链接 `https://github.com/Lobing11`（通过系统浏览器打开）；使用公开信息，不写私人联系方式。
3. **GitHub 仓库**：仓库链接 `https://github.com/Lobing11/opencode-harmony`，可点击打开；展示 License/文档入口（按实际 License 生效后补充）。
4. **检查更新**：
   - 数据源：GitHub Releases API `GET https://api.github.com/repos/Lobing11/opencode-harmony/releases/latest`（请求头带 `User-Agent` 与 `Accept: application/vnd.github+json`；不带任何 token/凭据）。
   - 只读字段：`tag_name`、`name`、`body`、`html_url`、`published_at`；按 SemVer 与当前 `versionName` 比较（忽略前导 `v`）。
   - 状态：`idle / checking / up-to-date / update-available / error`；成功后缓存最近检查结果与时间到 preferences（降低 60 次/小时匿名限频影响）。
   - 显示：有新版本时展示版本号、发布时间、Release 说明摘要与“前往 Release 页面”按钮（系统浏览器打开 `html_url`）；不自动下载/安装 HAP。
   - 异常：超时（建议 8 秒）、无网络、API 限频/返回异常时显示可读提示与“在浏览器打开 Release 页面”兜底。
5. **其他**：应用内隐私说明（本地凭据安全存储、不采集文件内容）；返回导航；浅/深色主题；全部用户可见文本走 `string.json`。

**验收与测试**
- 云端存在新版本时显示“有新版本 vX.Y.Z”；当前已是最新时显示“已是最新版本”；无网络/超时时显示错误与兜底入口。
- `UpdateService`（或同等命名）与 `UpdateClient` 接口可被 Fake 替换；SemVer 比较、响应解析、错误分类有 host 单测。
- 真机：版本号显示正确、链接可在浏览器打开、返回后状态保持、日志无凭据/敏感信息。

### 5.7 鸿蒙能力 PoC 与参考实现策略

> 以下候选 API 需在 `D:\DevEco Studio\sdk\default`（API 26）实测确认；PoC 不通过必须采用降级方案。  
> 实现参考优先检索“鸿蒙代码工坊”、华为开发者联盟/OpenHarmony 官方示例与 Gitee 开源组件，只复用许可证兼容的代码并记录来源链接与适配结论到 `docs/`（Sprint 1 任务 V1.1-02/03/04/05）。

| PoC 项 | 候选能力/API（以 SDK 实测为准） | 通过标准 | 失败回退 |
|---|---|---|---|
| 1. 文件选择 | `@ohos.file.picker` / DocumentViewPicker、PhotoViewPicker；`@ohos.file.fs` 流式读取 | 单选/多选、100MB 文件不 OOM、重启后 URI 权限行为明确 | 支持应用内文件/相册流式复制到沙箱后再传输 |
| 2. 系统分享接收 | Want/Share Kit 接收分享/打开方式（MIME 过滤、多文件） | 从文件管理/相册分享到本应用可拿到文件 URI 并发送 | 仅应用内文件选择入口，文档说明限制 |
| 3. 保存/导出 | 文件保存选择器、媒体库写入（如适用） | 接收文件可保存到用户选择目录/相册，重名处理正常 | 保存到应用沙箱并提供系统分享/导出 |
| 4. 后台/长时传输 | `@ohos.resourceschedule.backgroundTaskManager`、通知权限 | 明确锁屏/切后台/长时传输存活边界与通知表现 | 前台传输 + 可恢复队列 + 明确提示 |
| 5. 网络与 TLS | `@ohos.net.http` 流式上传下载/进度/取消、`@ohos.net.webSocket`、TLS 证书校验 | 进度/取消/断网恢复可靠；自签名证书信任或固定方案可行 | 应用层 AEAD 加密（密钥存 Asset/HUKS） |
| 6. 局域网发现 | mDNS/NSD 或 UDP 广播 + 手动 IP/二维码 | Windows 防火墙下发现可用；不可用时手动可用 | 默认二维码/手动 IP，发现仅作增强 |
| 7. 密钥与凭据 | `@ohos.security.asset`、`@ohos.security.huks` | 配对 token、设备密钥生成/存储/签名、生物认证可行性 | 仅 Asset Store Kit 存令牌 |
| 8. 鸿蒙跨设备入口 | 分布式/跨设备分享相关 Kit、设备管理入口 | 明确第三方应用可使用的系统入口边界 | 系统分享面板 + 应用内设备列表，不承诺系统入口 |
| 9. 终端渲染 | ArkWeb + 本地 xterm.js + JavaScriptProxy | 10k 行滚动、中文输入法、复制粘贴、resize 正常 | 自研轻量原生终端组件（高风险备选） |
| 10. SSH 组件 | Bridge 侧 Go `x/crypto/ssh`+`pkg/sftp` 或 Node `ssh2` | 与银河麒麟 OpenSSH 互通、认证、PTY、断线检测 | 锁定已验证版本并纳入依赖安全监控 |

---

## 6. 任务拆分（角色与职责）

| 域 | 主要任务（WBS） | 交付物 | 参与角色 |
|---|---|---|---|
| 产品 | P1：下一阶段 PRD 与用户故事；P2：优先级与验收标准定稿；P3：内测反馈与指标方案（含关于页/更新策略） | PRD、验收清单、迭代评审记录、指标定义 | 产品经理 |
| 设计 | D1：信息架构（设备/终端/文件/传输/关于）；D2：关键流程线框（配对、传输中心、终端、文件浏览、关于页）；D3：深色模式、平板适配、空/错/加载态规范 | 设计稿、交互规范、组件状态表 | 设计师 |
| 客户端 | C1：Bridge 协议适配层与设备管理；C2：配对与安全存储；C3：传输中心与状态机 UI；C4：文件选择/分享/保存接入；C5：关于页与检查更新；C6：终端页与文件浏览（V1.2）；C7：诊断日志与崩溃监控接入 | ArkTS 模块、Host 单测、真机功能 | 客户端开发 |
| 服务端/传输 | S1：Bridge 服务骨架与安装包；S2：配对/TLS/鉴权；S3：文件 API 与路径沙箱；S4：分片续传/校验/冲突/任务持久化；S5：SSH/SFTP 与终端通道；S6：中转与回收站/审计日志 | Bridge Windows 包、协议文档、集成测试 | 服务端/传输开发 |
| 测试 | T1：测试矩阵与用例库；T2：单测/协议契约测试/故障注入；T3：真机与多设备联调（Nova + Windows 11 + 银河麒麟）；T4：安全专项与性能基准 | 测试报告、缺陷清单、性能与安全结论 | QA/测试 |
| 发布 | R1：构建脚本、版本号与 CHANGELOG；R2：内测通道与发布说明；R3：GitHub Release/签名包发布与回滚预案 | 发布包、Release Note、升级/回滚文档 | 发布负责人 |

---

## 7. 假设、已确认与待确认问题

### 7.1 关键假设

1. 主要网络场景为同一局域网/Wi-Fi；手机连接电脑 Bridge，银河麒麟由 Bridge 通过 SSH/SFTP 访问；不承诺公网穿透。
2. 用户允许在电脑上运行 Bridge 伴随程序（后台进程或系统服务），防火墙可放行配置端口。
3. 首期 SSH 认证支持密码和密钥导入；私钥默认保存在 Bridge，手机只保存设备访问 token。
4. 文件权限默认只开放用户配置的允许目录（如主目录/项目目录/共享目录）；删除默认走回收站并二次确认。
5. 按 1 名客户端 + 1 名服务端 + 兼职设计/测试估算工作量；不引入云服务作为必需依赖。
6. 默认不上传文件内容到第三方云；崩溃监控与使用统计需明示授权。
7. 鸿蒙参考实现只使用开放许可证（MIT/Apache-2.0/BSD 等）允许复用的代码，并在文档记录来源；不确定许可证的代码只借鉴思路、不直接拷贝。

### 7.2 已确认问题

| 编号 | 问题 | 结论 |
|---|---|---|
| Q1 | 是否接受 PC Bridge 伴随服务？ | **接受**，手机经 Bridge 访问 PC 与 Linux（见 D1） |
| Q7 | 6/6/8/10 周排期是否确认？ | **确认作为估算基线**；进度不固定，随时可断续推进（见 D2） |

### 7.3 仍需确认的问题

| 编号 | 问题 | 建议默认 |
|---|---|---|
| Q2 | 银河麒麟之外，后续首个扩展发行版？是否需要跳板机/端口转发？ | 先只验收银河麒麟 V10 SP1；其他发行版与跳板机放 V2.0 评估 |
| Q3 | 文件删除/写入在 V1.x 何时开放？是否需要审计导出？ | 删除默认回收站；审计导出放 V1.3/P2 |
| Q4 | 主要场景偏向“手机控制电脑与 Linux”还是“办公文件互传”？ | V1.1 先传输与 PC 文件，V1.2 做 SSH 与 Linux 文件 |
| Q5 | 内测发布渠道：GitHub Release 附加 HAP还是 AppGallery Connect 内测？ | GitHub Release 继续；商店内测需确认签名与账号权限 |
| Q6 | 是否接入崩溃监控/匿名统计？ | 先本地诊断日志 + 用户主动导出；V1.3 再评估监控 |
| Q8 | 未来是否商业化/团队协作？ | V2.0 预留接口，不提前做付费功能 |
| Q9 | 检查更新是否需要支持镜像或自定义更新源？ | 默认 GitHub Releases API + Release 页兜底；后续按网络情况评估 |

---

## 8. 断续推进与接力工作流（新对话必读）

> 用户的任务进度不固定，可能随时回来继续做一小段。本工作流保证任何新对话都能从当前状态平滑接手。

### 8.1 进度真相来源

1. **任务状态**：本文 §4 的勾选状态（`[ ] / [~] / [x] / [!]`）。完成一项立即更新；未验证不得标 `[x]`。
2. **过程细节**：本文 §9 进度日志（日期、任务 ID、做了什么、验证结果、关联提交、下一步）。
3. **代码与发布事实**：`git status` / `git log --oneline -10` / `git tag` / `CHANGELOG.md`。
4. **时间估算只作参考**：不按日期判定延期，不因“时间到了”跳过验收；不擅自缩减已冻结的 V1.1 范围。

### 8.2 开始或继续工作时的固定步骤

1. 阅读：`AGENTS.md` → `docs/WORKFLOW.md` → 本文（至少 §0、§4、§8、§9）→ `CHANGELOG.md`。
2. 检查仓库：`git status`、`git log --oneline -10`、`git tag --sort=-v:refname | head`。
3. 定位当前任务：
   - 存在 `[~]` 时优先续做该任务（查看 §9 记录的下一步与文件清单）；
   - 否则取当前版本（默认 V1.1）编号最小的 `[ ]`；
   - 若用户指定了其他任务，以用户指令为准并在日志中记录范围调整。
4. 开始前先说明本小步计划与验证方式；每次尽量完成一个可验证的小切片（遵守 AGENTS.md 规则 10：变更小、可测试）。
5. 完成后：运行构建/单测/真机验证（按任务需要），更新 §4 勾选与 §9 进度日志，必要时更新 README/CHANGELOG；不要只改代码不更新文档。
6. 提交/推送/发版仅在用户明确要求时执行；发版按 `docs/WORKFLOW.md` §7 清单执行（版本号、CHANGELOG、构建、真机安装、tag、push）。
7. 如果中途被打断：把任务标为 `[~]`，在 §9 写清已改文件、已验证项、未验证项与下一步命令，方便下个对话直接续做。
8. 如果被阻塞：标 `[!]` 并写明阻塞原因、需要的用户决策或外部条件；不要静默跳过或猜测。

### 8.3 用户说“继续”时的响应约定

- 先读取 §4 与 §9，报告当前版本/进行中任务/下一项任务；
- 直接续做最小下一步，不重复询问已确认决策（D1–D7）；
- 全部完成后给出验证证据；如果当前版本退出标准已满足，提示是否进入下一版本/发布，但未获明确授权不自动发版。

### 8.4 决策与范围变更

- 新决策追加到 §0 决策表或 §9 日志（保留原决策，标注取代关系）；
- 新增任务使用新编号追加到对应 Sprint 末尾，不重排既有编号；
- 推迟/取消任务需用户确认并在 §9 记录原因。

### 8.5 执行自动化：Goal 模板与 Hook 门禁

> 目标：把 §8 的流程从"靠 AI 自觉"变成"机器强制"，让任何新会话都能自动按同一套规矩干活。

**Goal（目标）模板**：见 `docs/GOAL_TEMPLATE.md`（模板 A 单任务切片 / B 整段 Sprint / C 验收回归，附四要素说明与自检清单）。
用法：输入框 `/` → 命令菜单选「目标」（直接输入 `/goal` 不会进入 Goal 模式）。
Goal 只负责"主动推进"（自查是否达标、未达标自己选下一步），仍受当前任务范围、用户控制、预算与实际证据约束。

**Hook 门禁**：项目级 `.minimax/hooks.json`（随仓库提交，协作者共享），三条：

| 事件 | 作用 |
|---|---|
| `SessionStart` | 会话开始前注入"先读 §4/§8/§9、每切片更新任务板与 §9、不提交不发版"的上下文 |
| `PreToolUse`（matcher `bash`） | 检测到要执行 `git commit` 且 `docs/ROADMAP.md` 未变更时，**拦下这次提交**并说明原因 |
| `Stop` | 收工前发现"`entry/src` 有改动但 `docs/ROADMAP.md` 没动"时，让 AI **再收尾一次**并说明要补什么 |

启用：设置 → 钩子 → 项目 → 选中本项目并打开开关（改动事件 / matcher / 命令 / 超时后开关会被再次关闭，需重新打开；**从下一轮对话起生效**）。
约束：命令超时 1–10 秒；项目 Hook 会进版本库，**绝不写密钥**；Hook 只做检查与拦截，不代替人做提交 / 发版决定。

**边界**：Goal 与 Hook 都不改变 §8.2 第 6 步——提交、推送、发版仍然只在用户明确要求时执行。

---

## 9. 进度日志

| 日期 | 任务/阶段 | 状态 | 变更与验证 | 关联提交 |
|---|---|---|---|---|
| 2026-12-20 | v1.0.0 发布完成；V1.1 规划冻结 | 规划完成 / V1.1 未开始 | 确认 D1 PC Bridge 与 D2 排期基线；Linux 首版范围定为银河麒麟；新增 V1.1 关于页；纳入鸿蒙代码工坊等开放示例调研；建立 §4 任务板与接力工作流 | `f90e36c`（v1.0.0） |
| 2026-12-20 | V1.1-01 产品 PRD 与交互流程冻结 | 完成 | 新增 `docs/PRD_V1.1.md`：范围与入口（首页 [设备]、设备列表 [传输]、ServerConfigPage 关于入口）、设备列表/配对（扫码+6 位码+证书指纹确认）/传输中心（状态机、冲突四选一、SHA-256、持久化与重启边界）/RemotePickPage 只读下载选择器/系统分享与保存入口/关于页与检查更新（GitHub Releases、8 秒超时、缓存、5 状态与错误分类），含线框、文案键清单、V1.1-11~20 验收映射与 12 项冻结决策 PRD-D1~D12；P0 无待决问题。验证：与 ROADMAP §3.2 验收标准及 §5.6 关于页规格逐条对照一致，文档结构/代码围栏检查通过；纯文档切片，无代码与构建/单测变更。下一步：V1.1-02 鸿蒙 PoC（Document/Photo Picker 选文件并流式复制到沙箱） | `0be3a9f` |
| 2026-12-20 | V1.1-02 鸿蒙 PoC：Picker 选文件 → 流式复制到沙箱 | 完成 | 新增 PoC：`services/FileImportService.ets`（1MiB 分块流式复制 + 边读边算 SHA-256 + 目标哈希复核 + `hidebug.getPss()` 采样 + 100MB 合成文件 + URI 探测）、`storage/PocFileStore.ets`、`pages/FilePickerPocPage.ets`、`utils/Hex.ets`/`FileSize.ets`、`test/FileImport.test.ets`；`ServerConfigPage` 临时入口 + `HomePage` 路由。真机（nova 14 Ultra / OpenHarmony 7.0.0.111）实测：合成 100MB 复制 104,857,600 B/260ms，PSS 52,201→峰 54,980 KB（+2.8MB），哈希一致；DocumentViewPicker 10.98MB PDF 61ms、PSS +1.7MB，哈希一致；PhotoViewPicker 2.32MB JPG 41ms，哈希一致；Picker 多选 2 项依次复制成功；经 Picker 选 79.37MB PDF 250ms、PSS 53,237→峰 58,383 KB，哈希一致。URI 权限：同进程切后台 3s/60s 再回前台文档 URI 仍可读；`aa force-stop` 冷启动后文档 URI 报 13900001 不可读，媒体 URI 仍可读；结论：选择后立即转存沙箱、只持久化沙箱路径。验证：`scripts/test.ps1` 127/127 通过（124 基线 + 3 新增），`scripts/build.ps1` 通过并真机验证。文档：新增 `docs/POC_V1.1.md`，AGENTS.md 记录 Picker 事实。下一步：V1.1-03 系统分享接收与保存到文件管理 | `3649d93` |
| 2026-12-20 | V1.1-21 接力执行自动化：Goal 模板 + 项目级 Hook 门禁 | 完成 | 新增 `.minimax/hooks.json`（SessionStart 注入接力上下文、PreToolUse 提交前拦截、Stop 收工自检）与 `docs/GOAL_TEMPLATE.md`（Goal 四要素、A/B/C 三套模板、本仓库默认边界与自检清单）；ROADMAP §4 按 §8.4 追加 V1.1-21（编号不重排）、§8.5 记录执行自动化、退出标准扩展到 V1.1-21。验证：hooks.json JSON 解析通过（事件 SessionStart/PreToolUse/Stop）；用代表性载荷实跑全部命令——提交前门禁在 ROADMAP 未变更时 exit 2、已变更时 exit 0；Stop 自检在代码改动未同步任务板时 exit 2、`stop_hook_active=true` 时 exit 0；sh 与 Windows（commandWindows）两套命令结果一致；SessionStart 正确输出接力上下文。启用：需在 设置 → 钩子 → 项目 打开开关，从下一轮对话生效。下一步：V1.1-03 系统分享接收与保存到文件管理 | `e72f477` |
| 2026-12-20 | V1.1-03 鸿蒙 PoC：系统分享接收与保存到文件管理 | 完成 | 新增 `services/ShareReceiveService.ets`（`systemShare.getSharedData` 解析 `ohos.want.action.sendData` + 立即流式转存沙箱）、`FileImportService.writePathToUri`（写入保存 URI 并读回校验）、`EntryAbility` onCreate/onNewWant 接入、`HomePage` 分享结果监听自动打开 PoC 页、`FilePickerPocPage` 分享结果卡片与保存按钮、`module.json5` sendData skills（含 `general.object`）。真机（nova 14 Ultra / OpenHarmony 7.0.0.111）：保存 2MB 到 Download 成功（40ms，SHA-256 一致，文件管理可见）；相册分享照片成功（2,320,567B/40ms，哈希一致）；文件管理分享 `.bin` 成功（2,097,152B/185ms，哈希一致）。关键发现：仅声明 `general.file` 等时文件管理分享不显示本应用，加入 `general.object` 后才出现。验证：`scripts/test.ps1` 127/127，`scripts/build.ps1` 通过真机验证；文档 `docs/POC_V1.1.md`。下一步：V1.1-04 后台/锁屏传输、通知权限与保活边界 | `3649d93` |
| 2026-12-20 | V1.1-04 鸿蒙 PoC：后台/锁屏传输（部分完成，真机锁屏阻塞） | `[!]` 阻塞 |  新增 `services/BackgroundTaskService.ets`（通知权限检查/申请 + `backgroundTaskManager` DATA_TRANSFER 长时任务启停）、`module.json5` 增加 `ohos.permission.KEEP_BACKGROUND_RUNNING` 与 `EntryAbility.backgroundModes: [`dataTransfer`]`、`FilePickerPocPage` 增加“后台传输 60 秒（开启长时任务）/30 秒（不开启长时任务）”按钮与 `BG_*` 日志。  已验证：`scripts/test.ps1` 127/127、`scripts/build.ps1` 通过；真机（nova 14 Ultra / OpenHarmony 7.0.0.111）通知授权弹窗出现并允许（`BG_NOTIF_PERM before=false after=true`），长时任务启动成功（`BG_TASK_START started=true`），按 Home 退后台 + 熄屏 35 秒期间 `BG_TICK` 每秒连续推进（tick 38–55/60 连续），60 tick 写入 15,728,640 B 后 `BG_TASK_STOPPED`。  未验证：无长时任务对照组 30 秒、通知栏持续任务通知截图、权限拒绝/启动失败降级路径实测。  阻塞：熄屏测试后设备进入锁屏，`uitest` 上滑/底部手势均未能解锁，`aa start` 报 `10106102 device screen is locked`，需用户手动解锁并保持亮屏。  下一步：解锁后跑 30 秒对照组并查看通知栏，随后勾选 V1.1-04 并继续 V1.1-05 | `3649d93` |
| 2026-12-20 | V1.1-04 鸿蒙 PoC：后台/锁屏传输（阻塞解除并完成） | 完成 | 用户手动解锁后完成对照组：`script test` 127/127、构建通过；对照组“后台传输 30 秒（不开启长时任务）”退后台 12 秒期间 `BG_TICK` 冻结在 tick 6（elapsedMs=5043），回前台 tick 7 恢复（elapsedMs=25231，空洞约 20 秒），`BG_LOOP_DONE mode=foregroundOnly ticks=30 elapsedMs=49316 extraMs=19316`；结合长时任务组（后台+熄屏 35 秒 tick 38–55 连续、60 tick 完成）确认保活边界：长时任务可后台/锁屏持续，前台模式会被冻结需恢复队列；降级分支 `BG_FALLBACK foregroundOnly` 已实现，通知栏截图与权限拒绝分支未单独真机触发；详见 `docs/POC_V1.1.md` V1.1-04 节。下一步：V1.1-05 HTTP 流式上传/下载/取消、WebSocket、TLS/证书校验 | `3649d93` |
| 2026-12-20 | V1.1-05 鸿蒙 PoC：HTTP 流式上传/下载/取消、WebSocket、自签名 TLS/证书校验 | 完成 | 新增测试脚手架 `scripts/poc/v1105-server.mjs`（Node 零依赖：HTTP 下载限速/分块上传+offset+SHA-256/WebSocket 回显/自签名 HTTPS/证书下载）、`services/NetworkPocService.ets`、`pages/NetworkPocPage.ets`、`HomePage` 路由、`ServerConfigPage` 临时入口、`string.json`；经 `hdc rport` 回环连接 PC 测试服务器，真机（nova 14 Ultra / OpenHarmony 7.0.0.111）实测：流式下载 50MB 成功（52,428,800B/12,522ms/status 200，PSS 峰值 94,491KB，无 OOM）；下载 2MB 处 `destroy()` 取消（await 报 2300023 视为取消，received=2,097,152，服务器 2,228,224B 中止）；分块上传 30MB 成功（60×512KB，3,250ms，serverReceived=31,457,280，SHA-256 一致）；上传 2MB 处取消成功；WebSocket 文本回显成功（38ms，close 1000）；HTTP 下载证书 1,170B 到沙箱；HTTPS 自签名默认校验失败 2300060，`caPath` 指向沙箱 PEM 时成功 200（27ms）。结论：自签名 TLS 可行，无需回退应用层加密；wss/HTTPS 上传留后续。验证：`scripts/test.ps1` 127/127，`scripts/build.ps1` 通过并真机验证。文档：`docs/POC_V1.1.md` 追加 V1.1-05 节，AGENTS.md 记录网络 PoC 事实。下一步：V1.1-06 Bridge 技术选型 PoC 与最小服务骨架 | `3649d93` |
| 2026-12-20 | V1.1-06 Bridge 技术选型 PoC（Go vs Node/TS）与最小服务骨架 | 完成 | 选型：Go 未安装（安装工具链需用户批准），DevEco 自带 Node 24.14.1 / 系统 Node 26.13.1 可直接原生运行 TypeScript，**选定 Node.js + TypeScript（零运行时依赖）**并写入 §0 D8。新增 `bridge/`：`package.json`、`src/config.ts`（默认 0.0.0.0:4098、--host/--port/--help、BRIDGE_HOST/PORT、1–65535 校验）、`src/server.ts`（`GET /api/v1/info` 返回 service/name/version/protocolVersion/status/capabilities/uptime/time；`GET /health`；404/405 JSON；结构化请求日志）、`src/main.ts`（启动日志 startupMs/rssKb/heapUsedKb、优雅退出）、`test/info.test.ts`、`README.md`。验证（Windows 11）：`node --test bridge/test/info.test.ts` 在 Node 24.14.1 与 26.13.1 均 5/5 通过；实跑 `--host 127.0.0.1 --port 4098`：startupMs=286、rssKb=67004、heapUsedKb=12094；curl `/api/v1/info` 200 JSON、`/health` 200、未知路由 404、POST info 405。App 无改动，`scripts/test.ps1` 基线 127 条不变。文档：`docs/POC_V1.1.md` 追加 V1.1-06 节。下一步：V1.1-07 Bridge 协议 v0.1 文档 | `6833376` |
| 2026-12-20 | V1.1-07 Bridge 协议 v0.1 文档 | 完成 | 新增 `docs/BRIDGE_PROTOCOL.md`：传输（HTTPS TLS1.2+ 自签证书 + 指纹固定/caPath）、版本化（`/api/v1`、`protocolVersion 0.1`、`capabilities` 增量兼容规则）、通用响应（`{data}`/`{error:{code,message,retryable,details?}}`、`{data,cursor}`）、配对/令牌（回环管理端点 `pairing/start`、6 位码 300s TTL 一次性 5 次错误上限、`ochb://pair?v=1&host&port&code&fp` 二维码、`pairing/verify` 返回 Bearer token 只存哈希、最多 16 台设备）、文件 API（roots/list/stat、严格相对路径与 realpath 沙箱、游标分页与排序）、传输 API（upload/download 创建、分片 PUT 512KiB 推荐/4MiB 上限与 offset 校验、complete 校验 SHA-256 并原子提交、content Range 续传、DELETE 取消、状态机与幂等）、错误码总表（400–507 共 30+ code 及 retryable）、安全日志约定；与 V1.1-06 骨架 `/api/v1/info`、V1.1-05 实测（512KiB 分片、2300060/2300023、caPath）对齐。验证：文档结构检查、与骨架字段/PRD/ROADMAP 逐条对照；纯文档切片。下一步：V1.1-08 Bridge 配对与安全 | `0be3a9f` |
| 2026-12-20 | V1.1-08 Bridge 配对与安全：二维码/6 位配对码、token 签发/过期、TLS、日志脱敏 | 完成 | 新增 `bridge/src/tls.ts`（自签证书自动生成/加载、SAN、0600 私钥、DER SHA-256 指纹）、`pairing.ts`（6 位码 300s TTL/一次性/5 次错误上限/重开作废、令牌 32 字节 base64url 只存 SHA-256、设备记录持久化、最多 16 台、常量时间鉴权）、`qr.ts`（vendored MIT qrcode-generator 1.4.4 终端二维码）、`server.ts` HTTPS/配对/证书/鉴权路由与结构化日志、`main.ts`/`config.ts`（--data-dir/--cert/--key/--regenerate-cert）、`test/pairing.test.ts`；`.gitignore` 忽略 `/bridge/data/`；协议补充 `GET /api/v1/pairing/cert`。实测（Windows 11 / Node v24.14.1）：Bridge 单测 15/15 通过；自动生成证书指纹 `3f72dbb9…eedf32`，curl 不带 CA 失败（exit 60）、带 `--cacert` /info 200（capabilities `["health","pairing"]`）；`pairing/start` 返回 6 位码 + `ochb://pair` 载荷并打印 45 行二维码；错误码 `pairing_code_invalid`（attemptsRemaining 4）；verify 成功令牌 43 字符；重复使用 `pairing_code_used`；鉴权 401 missing/invalid → 有效令牌 404；日志中 token/配对码/Bearer 命中均为 0；state.json 仅含 tokenHash。App 单测 `scripts/test.ps1` 127/127 通过。文档：`docs/POC_V1.1.md` 追加 V1.1-08 节、`bridge/README.md`。**Sprint 1（V1.1-01~08、V1.1-21）全部完成**。下一步：等待用户确认进入 Sprint 2（V1.1-09 Bridge 文件 API） | `6833376` |
| 2026-12-20 | V1.1-09 Bridge 文件 API | 完成 | 新增 `bridge/src/errors.ts`（BridgeError 统一错误信封）与 `bridge/src/fs.ts`（RootConfig id/name/path/readOnly；路径校验拒绝 `..`、前导 `/`、盘符、反斜杠、控制字符、空段、尾斜杠；规范+realpath 与最近存在祖先校验，越界/符号链接逃逸 403 `path_outside_root`；`fs/roots`、`fs/list`（目录优先+名称不区分大小写排序、base64url offset 游标分页默认 200/上限 500、隐藏内部 `.part` 与逃逸符号链接）、`fs/stat`（缺失 404 `file_not_found`）；上传目录默认 `Downloads` 自动创建、只读根 403 `permission_denied`）；`server.ts` 鉴权后路由 fs；`config/main` 新增 `--roots`/`BRIDGE_ROOTS`（默认 `<dataDir>/files/Downloads`）；capabilities 更新为 `health/pairing/fs/transfers`。验证：`node --test` Bridge 单测 20/20（Node v24.14.1），含路径穿越/绝对路径/盘符/反斜杠/符号链接逃逸/分页/隐藏 `.part`/只读根用例。下一步：V1.1-10 传输引擎 | `6833376` |
| 2026-12-20 | V1.1-10 Bridge 传输引擎 | 完成 | 新增 `bridge/src/transfers.ts`（`TransferService`：上传 create 校验 direction/root/dir/name/size/sha256/chunkSize 64KiB–4MiB/conflictPolicy；分片 PUT offset 必须等于 receivedBytes 否则 409 `offset_mismatch`(expectedOffset)，1B–4MiB 否则 413 `chunk_too_large`，超 size → 409 `size_exceeded`，追加 `.part`；complete 校验 receivedBytes==size 与整文件 SHA-256（不一致 422 `checksum_mismatch`、未收齐 409 `incomplete`、已完成幂等 200），通过后同目录原子 rename 提交（覆盖策略旧文件保留到提交成功）；冲突策略 `keepBoth` → `name (1).ext`、`overwrite`、未给策略 409 `conflict`(existing)；下载 create 计算 size/sha256、GET content 支持 Range（206 + Content-Range、416 `range_not_satisfiable`、`X-Content-SHA256`）；DELETE 取消清理 `.part`/retainPart、幂等，已完成 409 `transfer_state`；活动任务上限 4 → 429 `transfer_limit_reached`(retryable)；`server.ts` 接入 transfers 路由与二进制读取/流式下载）。验证：Bridge 单测 20/20（含分片/offset 冲突/checksum 错误/原子覆盖/keepBoth/下载 Range/取消/鉴权/限额用例）。下一步：V1.1-11 客户端设备管理与配对 | `6833376` |
| 2026-12-20 | V1.1-11 客户端设备管理页 + 配对流程 + token 存 Asset Store Kit | 完成 | 新增设备模型/配对逻辑：`models/Device.ets`、`network/{BridgeError,BridgeTypes,BridgeClient}.ets`（`fetchCertificate` 公开证书引导 + 本地计算指纹比对、`verifyPairing`/`ping` 走 `caPath` 固定证书；错误信封解析 `details.attemptsRemaining`）、`storage/{DevicePreferences,AssetDeviceTokenStore,BridgeCertStore}.ets`（token 仅 Asset Store Kit，别名 `bridge_device_token_<deviceId>`；证书 PEM 存沙箱 `filesDir/bridge_certs/`）、`store/DeviceStore.ets`（增删改选/重命名/最近连接时间）、`services/PairingFlow.ets`（QR 载荷解析 `ochb://pair?v=1`、临时证书校验后按设备 ID 保存、错误映射）、`utils/{Sha256,Pem,CertFingerprint}.ets` 与 `base64.decodeBase64`；页面：`DeviceListPage.ets`（manage/select 模式、逐设备独立 `GET /api/v1/info` 在线检测、选中/重命名对话框/解绑二次确认/空错加载态）、`PairingPage.ets`（扫码用 `@kit.ScanKit` `startScanForResult(QR_CODE)`，失败/取消回退手动；手动地址/端口/6 位码实时校验、证书指纹确认页、配对中/成功/错误卡片与重试/返回修改）、`HomePage` 注册两页、`ProjectListPage` 顶部 `[设备]` 入口、`string.json` 新增 device_/pairing_ 文案。验证：`scripts/test.ps1` 148/148（127 基线 + 21 新增：SHA-256/指纹、QR 解析、inspect/complete 成功与各类失败、DeviceStore 增删选/重命名/解绑/token 先行写入、BridgeError 解析）；`scripts/build.ps1` 通过；真机（nova 14 Ultra / OpenHarmony 7.0.0.111，Bridge 经 `hdc rport 4098`）实测：首页 [设备] 与空态、手动配对到证书指纹确认（指纹与 Bridge 证书一致）→ 输错配对码提示“还可尝试 4 次”并清空 → 正确配对码成功添加“Hasee”、设备在线状态经 caPath ping 正常、`aa force-stop` 重启后设备留存、重命名“Hasee书房”生效并留存、解绑确认对话框取消/确认后回到空态；扫码模式可唤起系统扫码界面（扫描二维码/图库）并取消返回，重新扫码按钮正常；日志无 token/配对码输出。说明：[传输]/[上传]/[下载] 入口随 V1.1-12/13 页面一并接入。下一步：V1.1-12 客户端传输中心 | `3649d93` |
| 2026-12-20 | V1.1-12 客户端传输中心 | 完成 | 新增 `models/Transfer.ets`（任务模型、状态/错误/冲突常量、`keepBothName`、`progressPercentOf`、重启恢复 `applyRestartRecovery`、100 条淘汰 `pruneTasks`）、`services/TransferErrors.ets`（PRD §6.7 错误分类与自动重试判定）、`services/TransferMetrics.ets`（3 秒窗口 `SpeedTracker` 与 ETA）、`network/TransferGateway.ets`（`CancelFlag` 与网关接口）、`network/BridgeTransferClient.ets`（`/api/v1/transfers` 创建/查询/分片 PUT/complete/DELETE、`requestInStream` 下载支持 Range 与取消、Bearer+caPath、错误信封解析）、`services/TransferService.ets`（串行队列并发 1、状态机 queued→preparing→transferring→verifying→completed/failed/canceled、上传流式 SHA-256 与分片续传/offset 对齐、下载 `.part` 边写边校验+Range 断点续传+原子提交、取消与远端清理、失败/取消重试、仅网络/超时类自动重试最多 2 次间隔 2s/4s、409 conflict 四选一与批次“应用到全部”、跳过不重试、取消本批、重启中断恢复为 failed）、`storage/TransferPreferences.ets`（`transfer_tasks_v1` 单键 JSON）、`storage/LocalTransferFileStore.ets`（fileIo 分块读取/流式哈希/追加写/原子重命名）、`store/TransferRuntime.ets`（全局服务单例与设备令牌/证书解析）、`pages/TransferCenterPage.ets`（目标设备切换、进行中/历史分段、卡片状态/百分比/速度/ETA/校验一致、取消/重试/移除、冲突模态四选一+应用到全部+系统返回取消本批、标题栏 `[上传]` 经 DocumentViewPicker 多选流式转存沙箱后入队）、`DeviceListPage` 标题栏 `[传输·N]` 角标入口、`HomePage` 路由、`string.json` transfer_* 文案；修正 `bridge/src/main.ts` 默认根目录为 `dataDir/files` 使 `dir=Downloads` 落盘与协议示例一致。验证：`scripts/test.ps1` 170/170（127 基线 + 21 设备 + 22 传输引擎/纯函数用例：SHA-256 增量、keepBoth、重启恢复、淘汰、速度/ETA、错误分类、上传成功/自动重试续传/两次后失败再手动重试/401 不自动重试/校验失败重置续传/冲突保留双方+应用到全部/跳过/取消批次/移除限制、下载成功/Range 续传/本地冲突保留双方与覆盖/校验失败清理重试/取消活动任务/重启恢复）；`scripts/build.ps1` 通过；真机（nova 14 Ultra / OpenHarmony 7.0.0.111）实测：设备页 [传输] 进入传输中心空态与目标设备显示、[上传] 调起系统文件选择器选文件→转存沙箱→分片上传 Bridge 成功（远端文件 25B 落于默认根 `Downloads/och_upload_test.txt`，校验一致）、再次上传同名文件弹出冲突对话框（显示已存在 25 B·日期/新文件/目标路径/保留双方→`och_upload_test (1).txt`）选择保留双方后生成 `(1)` 文件且原文件保留、历史标签显示完成卡片与“校验一致”、`aa force-stop` 重启后历史记录保留；进度/速度/ETA/取消/重试续传/应用到全部由宿主单测覆盖（真机未单独触发大文件速率与取消场景）。下一步：V1.1-13 客户端文件选择、系统分享接入与接收文件保存 | `3649d93` |
| 2026-12-20 | V1.1-13 客户端文件选择、系统分享接入、接收文件保存 | 完成 | 新增 `network/FsGateway.ets` + `network/BridgeFsClient.ets`（`GET /api/v1/fs/roots`、`fs/list` 支持 path/cursor/limit，Bearer+caPath，错误信封解析）；`pages/RemotePickPage.ets`（只读远程选择器：认证准备/根列表或单根直入、面包屑跳转、目录进入、文件多选累积、分页 `onReachEnd` 加载更多与尾部 spinner、加载/空/错误三态与重试/返回、标题栏 `[下载(n)]` 入队沙箱 `files/downloads/<deviceId>/` 后返回传输中心）；`ShareReceiveService` 分享接收落盘改为 `files/shared_inbox/<ts>_<index>/<原文件名>` 保留原始文件名；`HomePage` 分享监听改为收集复制成功的沙箱路径并进入 `DeviceListPage(mode=select, sharedFiles)`，无文件时 Toast；`DeviceListPage` 选择模式点击设备后按唯一批次入队上传并 `replacePathByName` 进入传输中心；`TransferCenterPage` 标题栏新增 `[下载]` 进入 RemotePickPage，`[上传]` 改为底部来源弹层（文件 DocumentViewPicker 多选 / 照片或视频 PhotoViewPicker IMAGE_VIDEO 多选，复制到沙箱后入队），下载完成历史卡片新增 `[保存到文件管理]`（DocumentViewPicker.save + `writePathToUri`，失败 Toast“保存失败，已保留在应用内”并显示 `[分享/导出]` 兜底 ShareController 面板）；清理 `ServerConfigPage` 的 PoC 临时入口按钮与 HomePage 的 PoC 路由，`string.json` 新增 share_/remote_pick_/transfer_source_/保存分享文案。验证：`scripts/build.ps1` 通过（`scripts/test.ps1` 170/170 在 V1.1-12 基线后无新增单测变更，最终于 V1.1-15 复跑）；真机（nova 14 Ultra / OpenHarmony 7.0.0.111）实测：传输中心 [下载] → RemotePickPage 列出根 `Downloads` 目录 → 进入目录看到此前上传的 2 个文件 → 勾选 `och_upload_test.txt` → `[下载(1)]` 入队返回 → 历史显示“下载完成/← Downloads/och_upload_test.txt/25 B·校验一致/保存到文件管理”，沙箱 `files/downloads/<deviceId>/och_upload_test.txt` 存在且 SHA-256 校验一致；[上传] 来源弹层显示“文件/照片或视频/取消”；点击 `[保存到文件管理]` 调起系统保存选择器（文件名 `och_upload_test.txt`、目标 `agentTest`），本次未在保存器中确认写入（写入链路 V1.1-03 PoC 已验证 `writePathToUri`）；系统分享到本应用的完整 Want 链路本次未在真机重触发（V1.1-03 PoC 已验证 `sendData`+`general.object` 接收，本次改为按沙箱路径进入选择模式并需 V1.1-16 端到端复验）；照片/视频选择与分享导出按钮未在真机实际操作。下一步：V1.1-14 客户端关于页与检查更新 | `3649d93` |
| 2026-12-20 | V1.1-14 客户端关于页与检查更新 | 完成 | 新增 `services/UpdateService.ets`（`parseSemver`/`compareSemver`/`compareReleaseTag` 去前导 v/V、忽略 `-`/`+` 后缀、三段数字逐段比较；`buildUpdateRequest` 固定 `https://api.github.com/repos/Lobing11/opencode-harmony/releases/latest`、`User-Agent: OpenCodeHarmony/<versionName>`、`Accept: application/vnd.github+json`、8 秒超时且不带任何 Authorization/token；`parseRelease` 校验 tag_name/html_url/tag 合法；`classifyHttpStatus` 200/403/429/404/其他非 200 分类；`classifyFetchError` 超时/无网络/未知；`UpdateService` 五状态 idle/checking/up-to-date/update-available/error，成功写缓存、失败保留旧缓存不覆盖、缓存读写接口注入）、`network/GitHubUpdateClient.ets`（真实 `@ohos.net.http` 请求并按 2300028/timeout 消息分类超时）、`storage/UpdatePreferences.ets`（`update_check_cache_v1` 单键 JSON 读写与校验）、`pages/AboutPage.ets`（`bundleManager.getBundleInfoForSelf` 读 versionName/versionCode，图标/应用介绍/开发者 Lobing + GitHub 链接/仓库行/检查更新卡片各状态/隐私说明/开源页脚，`openLink` 打不开时复制链接到剪贴板并 Toast，进入只读缓存不自动请求，update-available 展示 tag/发布时间/6 行说明摘要/前往 Release 与重新检查，error 展示分类文案/重试/浏览器打开 Release 及旧缓存摘要）、`ServerConfigPage` 底部“关于 OpenCode Harmony”入口、`HomePage` 注册 AboutPage、`string.json` about_/update_ 文案）。验证：`scripts/test.ps1` 182/182（127 基线 + 21 设备配对 + 22 传输 + 12 更新检查用例：SemVer 解析/比较/预发布/非法输入、Release 解析与缺字段、HTTP 状态与网络/超时分类、请求 URL/头/无 Authorization、成功写缓存、相等或更旧视为最新、403/429/404/500 保留旧缓存不写、超时/网络/非法 JSON/非法 tag、缓存写失败仍返回成功、loadCache 不发请求并拒绝未知 compareResult）；`scripts/build.ps1` 通过；真机（nova 14 Ultra / OpenHarmony 7.0.0.111）实测：设置页底部入口 → 关于页显示 `版本 1.0.0 (1000000)`（运行时读取）、应用介绍/开发者/GitHub 仓库/隐私说明卡片渲染正常、点击 `[检查更新]` 实际请求 GitHub 后显示“✓ 已是最新版本 / 上次检查：12-20 15:04”（缓存写入，重启进入仍可读取），返回后再次进入不自动请求；开发者/仓库链接跳转、失败/超时/限频/格式异常界面与“前往 Release 页面”/兜底打开未逐一真机触发（分类与缓存由单测覆盖）。下一步：V1.1-15 单测与协议契约测试 | `3649d93` |
| 2026-12-20 | V1.1-15 单测与协议契约测试 | 完成 | 复核覆盖：应用宿主单测 `scripts/test.ps1` 182/182（`Failure: 0, Error: 0`；含既有 127 基线 + V1.1-11 设备/配对 21 条 + V1.1-12 传输状态机/速度/冲突/续传/持久化/重启恢复 22 条 + V1.1-14 更新检查 12 条）；Bridge 契约测试 `node --test bridge/test/info.test.ts bridge/test/pairing.test.ts bridge/test/fs_transfers.test.ts` 20/20 通过（Node v24.14.1；覆盖 `/api/v1/info` 能力、配对/令牌/日志脱敏、fs roots/list 分页排序/stat、路径穿越与盘符/反斜杠/symlink 逃逸、传输创建/分片 offset/checksum/原子提交/keepBoth/覆盖/只读根/下载 Range/取消/限额）；`scripts/build.ps1` 通过并已真机安装验证。本次同时同步 `bridge/README.md` 与 `AGENTS.md` 中默认根目录说明（root `downloads` -> `<dataDir>/files`，`dir=Downloads` 落盘 `<dataDir>/files/Downloads`）。**Sprint 2（V1.1-09 ~ V1.1-15）全部完成**；遗留待 V1.1-16 端到端复验项：系统分享 Want 完整链路、远端文件保存确认写入与分享导出兜底、大文件/批量/断网续传真机实测。下一步：Sprint 3 V1.1-16 端到端联调 | `3649d93` |
| 2026-12-20 | V1.1-16 端到端联调（Windows 11 + nova 真机） | 完成 | 详细记录见 `docs/ACCEPTANCE_V1.1.md`。环境：Windows 11 x64（PC 局域网 `192.168.2.26`）、Bridge HTTPS 自签证书（指纹 `2f:a7:…:5a:18`）监听 `0.0.0.0:4098`、nova 14 Ultra / OpenHarmony 7.0.0.111；`ping 192.168.2.26` 12ms/0% 丢包，以 LAN 链路完成主场景；断网续传用仓库既有 `hdc rport tcp:4098 tcp:4098` 回退链路（`hdc fport rm tcp:4098 tcp:4098` / `hdc rport` 模拟断网恢复，Bridge 不重启）。结果：100MB 上传 12,503 ms、下载 20,126 ms 且两端 SHA-256 一致（`118893…f643c`）；20×256KiB 批量上传/下载均 20/20 落盘、逐文件 SHA-256 0 不匹配（批量下载 11,680 ms）；断网续传：切断时 `.part` 3,145,728 B，断开 11s 后任务失败，恢复映射点击重试从 `.part` 3,686,082 B 续传 11,239 ms 完成且校验一致、`.part` 清理。过程中发现并修复 100MB 上传主线程阻塞被系统回收缺陷：`LocalTransferFileStore` 改用原生 `cryptoFramework.Md('SHA256')` 增量哈希+分块让出 UI 事件循环，修复后重测通过。下一步：V1.1-17 安全专项 | `a9928cd` |
| 2026-12-20 | V1.1-17 安全专项 | 完成 | 详细记录见 `docs/ACCEPTANCE_V1.1.md`。独立 Bridge 实例（`--data-dir bridge/data/security3 --log-file bridge/data/server.log`）执行 38 项 API 断言全部通过：配对码 5 次错误后 429 `pairing_too_many_attempts` 且正确码随即 400 `pairing_not_active`、新码 pairing/verify 成功；无令牌 401 `missing_token`、伪造令牌 401 `invalid_token`、有效令牌 200；路径穿越/绝对路径/盘符/反斜杠/NUL 共 9 类全部 400 `path_invalid`；`root=nope` 403 `root_not_allowed`；上传名称/目录/下载路径穿越均 400 拒绝；Windows junction 逃逸路径 list/stat/download 全部 403 `path_outside_root` 且目录列表隐藏逃逸项；重复分片/跳号分片 409 `offset_mismatch`(expectedOffset=5)、错误 SHA complete 422 `checksum_mismatch` 并置 failed 后 DELETE 清理 200、正确分片与 complete 200 verified、已完成 DELETE 409 `transfer_state`、Range `bytes=4-` 206 返回正确片段、越界 Range 416、超 4MiB 分片 413。加固：Bridge 新增 `--log-file`/`BRIDGE_LOG_FILE`（默认 `<dataDir>/server.log`）仅写结构化日志，配对二维码/6 位码仅控制台输出不落盘；`pairing_failed`/`auth_failed` 日志改为归一化 `reason` 不含 `code`/`token` 字样。日志扫描：`bridge/data/server.log` 60 行，令牌/配对码字面量、authorization、bearer、password、pairing_code、code=、token 关键词全部 **0 命中**（独立 `grep -Eic ...` = 0）。下一步：V1.1-18 关于页验收 | `a9928cd` |
| 2026-12-20 | V1.1-18 关于页验收 | 完成 | 详细记录见 `docs/ACCEPTANCE_V1.1.md`。真机（nova 14 Ultra / OpenHarmony 7.0.0.111）：版本号运行时显示 `1.0.0 (1000000)`；开发者 `GitHub ↗` 与仓库行均通过 `openLink` 调起系统浏览器（地址栏 `github.com`）；联网检查更新成功显示 `✓ 已是最新版本 / 上次检查 12-20 15:36→15:38`；`aa force-stop` 重启并离线进入关于页仍显示缓存结果与上次检查时间（不自动请求）；飞行模式下点 `重新检查` 显示错误卡片“检查更新失败 / 当前无法连接网络，请检查网络后重试。”+`重试`+`在浏览器打开 Release 页面`+旧缓存摘要；恢复网络后 `重试` 成功恢复 `✓ 已是最新版本 / 上次检查 12-20 15:42`。修复验收发现缺陷：失败态旧缓存摘要误把 up-to-date 显示为“有新版本”（`AboutPage` 新增 `previousCompareResult` 按 compareResult 区分），修复后复测正确显示“上次检查结果：已是最新版本 · 12-20 15:38”。update-available 与 8 秒超时场景由 `Update.test.ets` 12 条宿主单测覆盖（真机未构造新 Release/黑洞端点，超出本轮边界）。下一步：V1.1-19 回归 v1.0.0 核心 | `a9928cd` |
| 2026-12-20 | V1.1-19 回归 v1.0.0 核心 | 完成 | 详细记录见 `docs/ACCEPTANCE_V1.1.md`。在 Windows 本机启动 `opencode v2.6.4 serve --hostname 0.0.0.0 --port 4096`（沿用已保存服务器配置与口令）。真机回归：服务器配置加载与 GET /api/project 成功显示 2 个项目（opencode / Yue）；进入项目显示会话空态并成功新建会话 V11-Regression；进入聊天页显示“实时连接已建立”，发送提示词后出现“正在生成回复…”与流式增量、随后“回复已完成”，消息包含 Markdown 标题/列表/Python 代码块并渲染；飞行模式断网出现“实时连接已断开，正在自动重连（第 4 次，间隔 8 秒）…”并继续退避至第 5 次（16 秒），恢复网络后自动回到“实时连接已建立”。原有 127 条宿主单测基线全部保留并通过（应用单测 182/182、Bridge 20/20，最终复跑见 V1.1-20 日志）。下一步：V1.1-20 文档与发布准备 | `a9928cd` |
| 2026-12-20 | V1.1-20 文档与发布准备 | 完成（发布候选就绪，待授权发版） | 详细记录见 `docs/ACCEPTANCE_V1.1.md` 与 `docs/RELEASE_V1.1.md`。版本号方案：按 `docs/CONVENTIONS.md` 公式目标 `1.1.0` / `versionCode 1010000`（`1×1,000,000 + 1×10,000 + 0×100`）写入 `CHANGELOG.md` `[1.1.0]` 草稿与 §9；**未改 `AppScope/app.json5`**（仍 1.0.0/1000000）。文档：`README.md` 更新 V1.1 口径（发布候选说明、新增能力、Bridge 快速开始、182 条单测基线、文档索引、DEBUG-ONLY 说明）；`CHANGELOG.md` 新增 `[1.1.0]` 草稿；新增 `docs/RELEASE_V1.1.md`（GitHub Release Notes 草稿、升级/安装、已知限制、内测分发与验收记录、发布前待授权动作清单）；`docs/ACCEPTANCE_V1.1.md` 记录 V1.1-16~20。PoC 调试件：5 个无入口文件标注 `DEBUG-ONLY`（不注册路由、未进入 `modules.abc`，HAP 二进制扫描 6 个标识 0 命中；仅 `resources.index` 残留未引用 PoC 文案），未删除文件。最终验证：`scripts/test.ps1` 182/182（127 基线保留）；Bridge `node --test` 20/20；`scripts/build.ps1 -Mode release -Clean` 通过生成 signed HAP 889,979 B（unsigned 847,585 B）并 `hdc install -r` 真机安装、启动正常且数据保留。V1.1 退出标准：前 4 项 `[x]`，第 5 项（仅在用户明确要求时发布）保持 `[ ]`；发版前需用户授权：① `AppScope/app.json5` 改 1.1.0/1010000 并复建 release 包；② commit 到 main 并打 `v1.1.0` tag；③ 创建 GitHub Release（附 HAP）；④ 可选内测分发。 | `a9928cd` |
| 2026-12-20 | V1.1 发版执行（用户授权全套发版：改号 + release 构建） | 完成 | 按 `docs/WORKFLOW.md` §7 清单执行：`AppScope/app.json5` `versionName` 1.0.0→1.1.0、`versionCode` 1000000→1010000（按 `docs/CONVENTIONS.md` 公式 `1×1,000,000 + 1×10,000 + 0×100`）；`scripts/build.ps1 -Mode release -Clean` 构建成功，signed HAP 889,980 B（unsigned 847,585 B），`SignHap` 步骤通过；`CHANGELOG.md` `[1.1.0]` 日期定为 2026-12-20，`README.md`/`docs/RELEASE_V1.1.md` 版本口径同步为发版中。后续动作已全部完成：提交 `a9928cd` → 标注 tag `v1.1.0`（`bb10ebb`）→ push main+tags → GitHub Release（2026-12-20 22:28 CST 上线，记录见下一行）。真机复装核验：1.1.0 HAP 覆盖安装成功，`bm dump` 与关于页均显示 `1.1.0 (1010000)`，既有服务器配置、设备与传输数据保留。 | `a9928cd` |
| 2026-12-20 | v1.1.0 正式发布（GitHub Release） | 完成 | 用户明确授权后按 `docs/WORKFLOW.md` §7 完成全套发版：发版提交 `a9928cd` → 标注 tag `v1.1.0`（`bb10ebb`）→ push `main` 与 tags（`origin/main` = `a9928cd`）→ GitHub Release <https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0>（标题 `v1.1.0 — PC Bridge 文件互传、设备配对与检查更新`，2026-12-20 22:28 CST 公开，非 draft / 非 prerelease）。附件 `entry-default-signed.hap` 889,980 B 上传成功（state=uploaded），GitHub 记录的 digest `sha256:f4310ab8803c3a73356779004289ad8a3dd702c0678dcad84af15cb2baed08b9` 与本地构建产物一致。环境备注：本机 `github.com` 直连不可达、`api.github.com` 可达，gh 全程走本地代理 `127.0.0.1:7897`，令牌存 gh 凭据库（scope `repo`）。发版前验证：应用单测 182/182、Bridge 20/20、release 构建通过、HAP 内 `module.json` 为 `1.1.0 / 1010000`、真机覆盖安装后关于页显示 `版本 1.1.0 (1010000)`。V1.1 退出标准第 5 项勾选 `[x]`。发布后端到端复核：真机关于页「重新检查」实测请求 GitHub Releases latest，返回 `tag_name = v1.1.0` 并显示「✓ 已是最新版本 / 上次检查 12-20 22:30」（当前版本 1.1.0 (1010000)），确认已发布 Release 可被客户端正常发现。 | `a9928cd`（发版提交） |
