# OpenCode Harmony

> HarmonyOS 7（API 26）原生 OpenCode 客户端 —— 用手机连上电脑上的 OpenCode Server，随时看项目、管会话、和 AI 编程助手对话。

**当前版本 `1.0.0`** · 阶段 **M5 完成**（自动重连、错误分类、UI 打磨、真机回归与 30 分钟稳定性验收已通过）· 状态：正式发布

## 这是什么

**手机是客户端，电脑是服务端。** OpenCode Server 跑在电脑上，手机通过同一 Wi-Fi 局域网访问它：

```
┌────────────────────────┐         Wi-Fi（同一网段）        ┌──────────────────────────┐
│  HarmonyOS 手机         │  ───────────────────────────▶   │  Windows 11 / Linux      │
│  OpenCode Harmony       │      HTTP + Basic Auth          │  OpenCode Server         │
│  ArkTS / ArkUI          │  ◀───────────────────────────   │  0.0.0.0:4096            │
│                          │        SSE（/api/event）        │  项目文件 + AI 工具环境   │
└────────────────────────┘                                  └──────────────────────────┘
```

**不做的事**：这不是重写 OpenCode，也不是把 Server 搬到手机上。手机端只负责呈现与交互，代码执行、模型调用、文件访问全部留在电脑。

## 当前进度

**M0 已完成并真机验证**：构建 → 签名 → 安装 → 启动，运行在 HarmonyOS 7.0.0 / API 26（MRT-AL10）。

**M1 已完成并真机验证**：网络层与 Basic Auth、明文 HTTP 策略、服务器配置页（IP / 端口 / 密码即时校验）、凭据安全存储（密码存入 Asset Store Kit，地址与端口存入 preferences，杀进程重启后自动恢复）、健康检查（`GET /api/info`，成功显示“已连接 · v2.6.4”，并区分 401 / 无法连接 / 超时 / 配置错误等提示；冷启动到显示已连接实测约 1.7 秒）。M1 里程碑已于 `0.2.0` 发布。

**M2 已完成并真机验证**：同一份 HAP 零改动连接银河麒麟桌面 V10 SP1（aarch64）上的 OpenCode Server 2.6.4；Windows 与麒麟端 `/openapi.json` SHA-256 完全一致，F03 真机连接与杀进程冷启动自动重连通过，F04–F06 接口响应结构对照一致。详见 `docs/LINUX_COMPAT.md`。

**M3 已完成并真机验证**：项目列表（`GET /api/project`）→ 会话列表（`GET /api/session?project=…`）→ 新建会话（`POST /api/session`），当前项目与会话 ID 存入 preferences；实测新建会话后完全杀进程再进入，自动回到会话列表并恢复选中态；超出最新 50 条的已选会话会经 `GET /api/session/{sessionID}` 校验，仅 404 才清除。入口改为 `pages/HomePage` 的 `Navigation` 单栈，服务器配置页变为设置页。M3 里程碑已于 `0.4.0` 发布。

**M4 已完成并真机验证**：`SseParser` / `EventStreamClient` 订阅 `GET /api/event`，`ChatService` 提供消息历史、`POST prompt` 与事件流；`ChatPage` 支持逐字流式回复、断流错误与重连、工具调用卡片（流式事件 + 历史 tool part）、完成摘要（tokens/结束原因）、结构化错误与中断原因展示。已完成消息通过 ArkWeb + 本地 markdown-it 渲染 Markdown，代码块带语言标签与复制按钮，CSP 仅允许本地资源。真机实测回复按增量事件逐字增长（276 → 490 → 670 → 690 字，SSE 41 个 delta / 5.8 秒），中断/失败/完成状态与 Markdown 表格/列表/代码块渲染均通过。M4 里程碑已于 `0.5.0` 发布。

**M5 已完成并真机验证**：SSE 断线自动重连（指数退避）、错误分类与服务端错误体展示、全局 UI 打磨（统一中性色设计令牌与浅/深色主题、重构项目/会话/新建/聊天/配置页面的卡片、按钮、输入框与状态提示，并同步 Markdown 样式）。`codelinter` 全量检查清零（0 缺陷）；Nova 真机回归（冷启动、杀进程、锁屏恢复、切换网络）通过；30 分钟连续稳定性验收通过（72 轮、0 崩溃、0 凭据日志泄漏）。M5 里程碑已发布为 `v1.0.0`。

**下一阶段（V1.1 → V2.0）**：已确认采用 PC Bridge 伴随服务，按 6/6/8/10 周估算基线推进（实际进度不固定，随时可从任务板继续）；Linux 首版支持银河麒麟桌面 V10 SP1；V1.1 新增“关于”页（软件与开发者介绍、GitHub 仓库链接、检查更新）。路线图、技术方案、V1.1 六周任务板与接力工作流见 [docs/ROADMAP.md](./docs/ROADMAP.md)。

<img src="docs/assets/m0-hello.png" alt="M0 真机运行" width="240">

## 功能范围（v1）

| 编号 | 功能 | 说明 | 状态 |
|---|---|---|---|
| F01 | 服务器配置 | 输入电脑 IP、端口和密码 | ✅ |
| F02 | 身份认证 | HTTP Basic Auth（用户名固定 `opencode`） | ✅ |
| F03 | 健康检查 | `GET /api/info` 判断连通与版本 | ✅ |
| F04 | 项目列表 | 列出服务端可见的项目 | ✅ |
| F05 | 会话列表 | 查看已有会话 | ✅ |
| F06 | 创建会话 | 新建 AI 对话 | ✅ |
| F07 | 发送消息 | `POST /api/session/{id}/prompt` | ✅ |
| F08 | 实时响应 | SSE 接收增量输出 | ✅ |
| F09 | 内容渲染 | Markdown、代码块 | ✅ |
| F10 | 本地安全 | 凭据存入 Asset Store Kit | ✅ |

v1 明确排除：终端、文件浏览、Git Diff、工具审批、MCP、语音。

## 环境要求

| 项 | 版本 / 路径 |
|---|---|
| DevEco Studio | 26.0.0.851（`D:\DevEco Studio`） |
| HarmonyOS SDK | API 26，platform `26.0.0`（`D:\DevEco Studio\sdk\default`） |
| 设备 | HarmonyOS 7.0 / API 26 真机（Nova） |
| 构建 | DevEco 自带 `hvigor`（本仓库不内置 wrapper）与 Node.js 24 |
| 服务端 | OpenCode 2.x（验证版本 2.6.4），端口 `4096` |

`compileSdkVersion` / `targetSdkVersion` / `compatibleSdkVersion` 三者都是 `26.0.0`，见 [build-profile.json5](./build-profile.json5)。

## 快速开始

### 1. 构建

```powershell
# 调试构建
powershell -ExecutionPolicy Bypass -File scripts/build.ps1
# 发布构建（v1.0.0 使用）
powershell -ExecutionPolicy Bypass -File scripts/build.ps1 -Mode release -Clean
```

产物：`entry/build/default/outputs/default/entry-default-signed.hap`

> 首次克隆需要先让 DevEco 生成签名配置，或执行 `scripts/signing.ps1 -Action on` 恢复本机签名。原因见 [docs/CONVENTIONS.md](./docs/CONVENTIONS.md#8-禁止事项)。

### 2. 跑本地单测（不需要手机）

```powershell
powershell -ExecutionPolicy Bypass -File scripts\test.ps1
```

脚本会读结果文件判定成败，末行应形如 `Tests run: 124, Failure: 0, Error: 0, Pass: 124, Ignore: 0`。
注意 `hvigor` 在用例失败时依然报 `BUILD SUCCESSFUL`，别只看构建结论。

### 3. 装到手机

`hdc` 随 SDK 提供、不在 PATH 上，直接用全路径：

```powershell
$HDC = "D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
& $HDC list targets                  # 应能看到设备序列号
& $HDC install -r entry\build\default\outputs\default\entry-default-signed.hap
```

> 设备上若装过 `versionCode` 更高的旧包，覆盖安装会被当成版本降级拒绝，先 `& $HDC uninstall com.lobing.opencodeharmony` 再装。

### 4. 起服务端（电脑上）

```powershell
$env:OPENCODE_PASSWORD = "换成你自己的长密码"
opencode serve --hostname 0.0.0.0 --port 4096
```

自测是否可达（换成电脑实际局域网 IP）：

```powershell
curl.exe -u opencode:<密码> http://192.168.2.11:4096/api/info
```

返回 JSON 即通。三步排查顺序：`401` 是密码错，连接被拒是端口/防火墙，`无可用模型` 是服务端没配 provider。

## 目录结构

```
OpenCodeHarmony/
├── AppScope/                     # 应用级配置（bundleName、versionName/versionCode）
├── entry/
│   └── src/main/
│       ├── ets/
│       │   ├── entryability/     # 应用入口
│       │   ├── pages/            # 页面
│       │   ├── components/       # 可复用 UI 组件
│       │   ├── models/           # 数据类型（从 /openapi.json 推导）
│       │   ├── services/         # 业务逻辑
│       │   ├── network/          # HTTP 客户端、SSE 解析
│       │   ├── storage/          # 配置与非敏感数据、Asset Store 凭据
│       │   ├── store/            # 跨页面状态
│       │   └── utils/            # 工具函数
│       └── resources/
├── docs/
│   ├── WORKFLOW.md               # 开发工作流程（阶段、循环、门禁、风险）
│   ├── ROADMAP.md                # 下一阶段路线图与 V1.1 任务板（V1.1 → V2.0）
│   ├── PRD_V1.1.md               # V1.1 产品需求与交互流程（冻结）
│   ├── POC_V1.1.md               # Sprint 1 鸿蒙能力 PoC 结论与实测数据
│   ├── GOAL_TEMPLATE.md          # 接力执行的 Goal 模板与 Hook 门禁说明
│   └── CONVENTIONS.md            # 命名与版本规范
├── .minimax/
│   └── hooks.json                # 项目级 Hook 门禁（提交前同步任务板、收工自检）
├── scripts/
│   ├── build.ps1                 # 本地构建
│   ├── test.ps1                  # 本地单元测试（宿主机运行，不需要手机）
│   └── signing.ps1               # 本机签名配置的保存/恢复
├── AGENTS.md                     # 给 AI 协作方的硬事实与规则
├── CHANGELOG.md
└── README.md
```

分层不变式：**页面不直接发 HTTP**，所有请求走 `OpenCodeClient`，凭据只经 `storage/`。

## 文档

| 文档 | 内容 |
|---|---|
| [docs/WORKFLOW.md](./docs/WORKFLOW.md) | 里程碑 M0–M5、日循环、分支与提交、发布流程、风险登记 |
| [docs/ROADMAP.md](./docs/ROADMAP.md) | 下一阶段（V1.1 → V2.0）目标、路线图、V1.1 六周任务板、技术方案与接力工作流 |
| [docs/PRD_V1.1.md](./docs/PRD_V1.1.md) | V1.1 产品需求与交互流程（冻结）：设备列表、配对、传输中心、系统入口、关于页与检查更新 |
| [docs/POC_V1.1.md](./docs/POC_V1.1.md) | Sprint 1 鸿蒙能力 PoC：Picker 选文件流式复制、100MB 内存实测、重启后 URI 权限结论 |
| [docs/GOAL_TEMPLATE.md](./docs/GOAL_TEMPLATE.md) | 接力执行的 Goal（目标）模板与 Hook 门禁说明：三套模板、默认边界、自检清单 |
| [docs/CONVENTIONS.md](./docs/CONVENTIONS.md) | 项目名称族、版本号公式、代码与资源命名 |
| [AGENTS.md](./AGENTS.md) | SDK 版本、服务端契约、平台坑位、开发规则（AI 协作必读） |
| [CHANGELOG.md](./CHANGELOG.md) | 版本变更记录 |

## 版本

`versionName` 用 SemVer，`versionCode` 按 `MAJOR×1000000 + MINOR×10000 + PATCH×100` 换算（`0.1.0 → 10000`）。完整规则与换算表见 [docs/CONVENTIONS.md](./docs/CONVENTIONS.md#2-版本规范)。

里程碑与版本对应：`0.1.0` M0 · `0.2.0` M1 · `0.3.0` M2 · `0.4.0` M3 · `0.5.0` M4 · `1.0.0` M5。

## 许可

尚未选定。在加入 LICENSE 之前，默认保留所有权利。
