# 开发工作流程

> 本文回答三个问题：项目分几步走、每一步怎么验收、一次改动怎么从想法落到 GitHub。
>
> 相关文档：[AGENTS.md](../AGENTS.md)（环境事实与硬约束）、[CONVENTIONS.md](./CONVENTIONS.md)（命名与版本）、[README](../README.md)（怎么跑起来）。

## 1. 项目边界（先定不做什么）

一句话：**手机是客户端，电脑是服务端。** 手机通过同一 Wi-Fi 局域网访问 PC 上的 OpenCode Server（默认 `4096` 端口），HTTP 发请求、SSE 收事件。

| | 做（v1 范围） | 不做（明确排除） |
|---|---|---|
| 通信 | 局域网 HTTP + Basic Auth + SSE | 公网穿透、TLS、多用户、多服务器聚合 |
| 数据 | 项目、会话、消息 | 文件浏览、Git Diff |
| 交互 | 发消息、看流式回复 | 终端、工具审批、MCP、语音 |
| 存储 | 服务器地址 + 凭据（Asset Store Kit） | 本地会话缓存（v1 不做） |

**为什么先写边界**：这个项目最容易失控的地方，是"顺手把服务端的能力搬到手机上"。每加一项都要付 SSE 协议、权限模型、状态同步的代价。凡超出本表的想法，先记进 §10 风险登记簿，不直接写代码。

## 2. 阶段划分

| 阶段 | 目标 | 关键交付 | 验收标准 | 状态 |
|---|---|---|---|---|
| **M0** | 工程初始化与真机运行 | DevEco 工程骨架、签名、GitHub 仓库、文档体系 | 手机上能跑起自己写的原生应用 | ✅ 已完成 |
| **M1** | 连接 Windows OpenCode Server | 网络层、服务器配置页、凭据安全存储、健康检查 | 手机点"测试连接"返回 200 并显示服务端版本 | ✅ 已完成 |
| **M2** | Linux Server 兼容 | 在 Ubuntu / Kylin 上复跑同一套联调 | 不改客户端代码即可连两类服务端 | ✅ 已完成 |
| **M3** | 项目与会话管理 | 项目列表、会话列表、新建会话、状态管理 | 新建会话后重启 App 仍在列表中 | ✅ 已完成 |
| **M4** | AI 聊天与实时通信 | SSE 客户端、消息发送、流式渲染、Markdown | 完整进行一次对话并逐字看到回复 | ✅ 已完成 |
| **M5** | 安全、体验与发布 | 断线重连、错误处理、UI 打磨、真机回归 | 形成可稳定使用的 v1.0.0 | ✅ 已完成（`v1.0.0` 已发布） |

阶段推进有两条硬规则：

1. **不为后一个阶段提前写代码。** M1 不做会话缓存，M3 不做流式渲染。
2. **每个阶段结束都能装到手机上跑。** 任何阶段内部都不允许出现"要等下个阶段才能验证"的状态。

## 3. 里程碑任务拆解

每个任务号对应一个可独立验收的切片（一个分支、一次提交或一个 PR）。

### M0 工程初始化（已完成）

- [x] DevEco Studio 26.0.0.851 + HarmonyOS SDK API 26（`26.0.0`）
- [x] Empty Ability / Stage 模型 / ArkTS 工程骨架
- [x] `bundleName = com.lobing.opencodeharmony`，真机签名与安装
- [x] 文档体系：`README` / `AGENTS.md` / `docs/WORKFLOW.md` / `docs/CONVENTIONS.md` / `CHANGELOG`
- [x] 版本基线 `0.1.0`（`versionCode 10000`）
- [x] Git 初始化与 GitHub 仓库 `opencode-harmony`

### M1 连接 Windows OpenCode Server

| 任务 | 内容 | 验收 | 状态 |
|---|---|---|---|
| M1-1 | `network/` 下封装 HTTP 客户端，注入 Basic Auth（用户名固定 `opencode`） | 本地单元测试可构造正确 `Authorization` 头，多字节字符不乱码 | ✅ 30/30 |
| M1-2 | 明文 HTTP 白名单：`network_config.json` + `module.json5` 注册 | 手机请求 `http://<PC-IP>:4096/api/info` 不被系统拦截 | ✅ 实测 |
| M1-3 | 服务器配置页：IP / 端口 / 密码表单 + 输入校验 | 非法 IP、空密码给出即时提示 | ✅ 真机 |
| M1-4 | `storage/` 用 `@ohos.security.asset` 存取密码 | 杀进程重启后配置还在；日志与界面不出现明文密码 | ✅ 真机 |
| M1-5 | 健康检查：`GET /api/info` | 成功显示服务端版本与"已连接"；401 / 拒绝连接 / 超时给不同提示 | ✅ 真机 |

**M1 的"DONE"定义**：插着手机、电脑开着 server，从冷启动到显示"已连接 · v2.6.4"不超过 5 秒，期间不出现明文密码。

> ⚠️ 两个已知坑位（细节见 AGENTS.md）：API 18+ 默认拦截明文 HTTP；`module.json5` 里注册网络安全配置的 metadata key 名需先按 API 26 核实，不要照抄旧教程。

### M2 Linux Server 兼容测试

- [x] 在银河麒麟桌面 V10 SP1（`KYLIN_RELEASE_ID=2503`，aarch64）使用已有 OpenCode Server 2.6.4 完成联调（未单独另测 Ubuntu / Debian）
- [x] 用同一个 APK 连接，逐条对比 F03–F06：F03 真机验证成功（含冷启动自动重连）；F04–F06 接口响应结构对照一致
- [x] 详细矩阵与差异记录见 `docs/LINUX_COMPAT.md`（Windows 与麒麟 `/openapi.json` 字节级一致）
- 验收：客户端零改动即连通两种服务端；若必须改动，说明之前把平台细节漏进了业务层，回头修架构而不是加 `if (isWindows)`。

### M3 项目与会话管理

- [x] `models/`：`Project`、`Session`、`Message` 类型（从 `GET /openapi.json` 推导，不臆造字段）
- [x] `services/`：`ProjectService`（`GET /api/project`）、`SessionService`（`GET /api/session?project=…&limit=50&order=desc`、`GET /api/session/{sessionID}`、`POST /api/session`）
- [x] `store/`：`AppState` 跨页面状态（当前项目、当前会话）+ `AppStateStore`，ID 经 preferences 持久化（不缓存会话数据）
- [x] 页面：`Navigation` 单栈，项目列表 → 会话列表 → 新建会话；服务器配置页作为设置目的地
- [x] 选中态边界：列表只取最新 50 条，超出范围的已选会话通过 `GET /api/session/{sessionID}` 校验，仅 404 才清除选中项
- 验收：新建会话后完全杀掉 App 再进入，列表与选中态正确恢复（真机已验证：新建 `M3 review` → 杀进程 → 冷启动直接回到会话列表且选中态保留）。

### M4 AI 聊天与实时通信（风险最高）

- [x] SSE 客户端：`requestInStream` + `dataReceive`，自维护 buffer，按事件分隔符切帧，UTF-8 增量解码（`decodeToString` 流式）
- [x] `POST /api/session/{id}/prompt`（**入队即返回**，回复从 `/api/event` 收）
- [x] 消息列表 + 流式气泡（打字机效果由增量事件驱动，不做假动画）；真机实测同一回复 276 → 490 → 670 → 690 字逐步增长（SSE 41 个 delta / 5.8 秒）
- [x] Markdown 与代码块渲染：ArkWeb + 本地打包 markdown-it 14.1.0（rawfile，CSP 仅本地资源）；代码块语言标签/横向滚动/复制按钮，暗色适配；高度回传驱动气泡自适应
- [x] 错误事件、工具状态事件、完成事件的呈现：工具卡片（流式 `session.tool.*` + 历史 tool part）、完成摘要（结束原因/tokens）、结构化错误（类型/HTTP 状态/重试建议/响应体）、中断原因、重试提示
- 验收：发一条消息能逐字看到回复；断流时界面给出明确状态，不卡死在"生成中"。

### M5 安全、体验与发布

- [x] SSE 断线自动重连（指数退避 1s→2s→4s→8s→16s→30s 封顶，连接收到数据后重置；400/401/403/404/Config 不重连，重连成功回读消息）
- [x] 错误分类与提示细化（403/409/429/502-504 独立分类；解析并展示服务端 `{_tag,message}` 错误体；统一错误卡片/详情/重试；配置页、列表页、聊天页同步）
- [x] UI 打磨（中性色设计令牌与浅/深色配色、统一 8pt 间距与圆角梯度、各页面卡片/按钮/输入/状态提示重构、Markdown 样式同步、真机截图检查）
- [x] `codelinter` 清零（CodeLinter CLI + ESLint 引擎全量检查 0 缺陷）
- [x] Nova 真机完整回归（冷启动、切换网络、锁屏恢复、杀进程）——已验证：冷启动恢复选中项目与会话；生成中强杀后重启回读完整回复；熄屏解锁后 SSE 自动重连；Wi-Fi 关闭显示第 1 次退避提示、恢复后重连且消息收发正常
- [x] 更新 README / CHANGELOG，打 `v1.0.0`
- 验收：连续使用 30 分钟不崩溃、不泄漏凭据。已通过：30.3 分钟 72 轮（72 条消息、12 次断流重连、4 次页面切换、7 次慢速流式），进程 PID 全程未变、0 崩溃、9 次 hilog 扫描 0 凭据命中，内存 158–176 MiB。

## 4. 一次改动的完整流程（日循环）

```
 0 同步基线 → 1 明确任务 → 2 写计划 → 3 实现 → 4 构建 → 5 真机验证 → 6 提交推送 → 7 合并打标
```

**0 · 同步基线**

```bash
git switch main
git pull --ff-only
```

**1 · 明确任务**——一句话写清"做完之后什么现象说明它成了"。写不出验收现象就说明任务没切够小。

**2 · 写计划**——先说要动哪些文件、为什么、怎么验证，再动代码。规则见 [AGENTS.md](../AGENTS.md) 的 Workflow 一节。

**3 · 实现**——分层不变式：页面不直接发 HTTP，所有请求走 `OpenCodeClient`，凭据只经 `storage/`。

**4 · 构建**

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build.ps1
```

构建失败先看第一条错误，不要一路往下改。

**5 · 真机验证**

```powershell
$HDC = "D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"   # hdc 不在 PATH 上
& $HDC list targets
& $HDC install -r entry\build\default\outputs\default\entry-default-signed.hap
```

**6 · 提交与推送**

```bash
git switch -c feat/m1-http-client
git add -A
git commit -m "feat(network): 封装 Basic Auth 的 HTTP 客户端"
git push -u origin feat/m1-http-client
```

**7 · 合并打标**——squash 合回 `main`，阶段性成果打 tag。

## 5. 分支模型

单人项目用**主干 + 短命分支**，不搞 `develop`/`release` 多层分支。

| 分支 | 用途 | 生命周期 |
|---|---|---|
| `main` | 永远可构建、可安装 | 永久 |
| `feat/<scope>-<name>` | 一个功能切片，如 `feat/m3-session-list` | ≤ 3 天 |
| `fix/<scope>-<name>` | 修缺陷 | ≤ 1 天 |
| `docs/<name>` `chore/<name>` | 文档、构建、依赖 | 当天 |

- 合并方式统一 **squash merge**，让 `main` 保持线性、一次提交对应一个可验收切片。
- 分支活过 3 天就说明任务切太大，拆掉重来。

## 6. 提交信息

格式 `type(scope): subject`，遵守 Conventional Commits。

| type | 用于 |
|---|---|
| `feat` | 新功能 |
| `fix` | 修缺陷 |
| `docs` | 文档 |
| `refactor` | 不改行为的重构 |
| `test` | 测试 |
| `build` | 构建、签名、依赖 |
| `chore` | 杂项（含版本号调整） |
| `perf` | 性能 |

`scope` 取模块或里程碑：`network` `sse` `ui` `storage` `store` `models` `build` `docs` `m1`…`m5`。

```
feat(network): 封装 Basic Auth 的 HTTP 客户端
fix(sse): 处理跨包截断导致的半帧错误
chore(release): 0.1.0 → 0.2.0
```

正文写**为什么**，不写"改了哪些行"——那是 diff 的活。关联任务写 `Refs: M1-2`。

## 7. 版本与发布

版本号规则见 [CONVENTIONS.md](./CONVENTIONS.md) §2，这里只讲发布动作。

**每个里程碑结束**：`MINOR` +1（`0.1.0 → 0.2.0`），打 tag `v0.2.0`。
**修 bug**：`PATCH` +1。
**M5 完成**：`1.0.0`。

发版清单（照抄执行，缺一项不发）：

1. `app.json5` 的 `versionName` 与 `versionCode` 同步更新（公式见 CONVENTIONS）
2. `CHANGELOG.md` 顶部新增该版本段，`[Unreleased]` 清空
3. `scripts/build.ps1` 构建 release 包，真机装一次
4. `git commit -m "chore(release): 0.1.0 → 0.2.0"`
5. `git tag -a v0.2.0 -m "0.2.0"`
6. `git push && git push --tags`

> 版本号一旦推给设备就不要再往回改：`versionCode` 变小会被系统当成版本降级，覆盖安装直接失败，只能先卸载旧包。

## 8. 质量门禁（Definition of Done）

一个任务只有全部勾上才算完成：

- [ ] `scripts/build.ps1` 通过，无新增警告
- [ ] 本地单元测试通过
- [ ] 真机上走通该任务的验收路径（模拟器不算）
- [ ] 没有把密码、`Authorization` 头写进日志
- [ ] 没有硬编码 IP、端口、密码
- [ ] 新增的 API 字段能对上 `GET /openapi.json`，不是猜的
- [ ] 文档/CHANGELOG 中受影响的部分已更新

本地单元测试（不需要真机）：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\test.ps1
```

结果文件 `entry\.test\default\intermediates\test\coverage_data\test_result.txt`，末行形如 `Tests run: 124, Failure: 0, Error: 0, Pass: 124, Ignore: 0`。**看这一行，不看 BUILD SUCCESSFUL** —— 编译通过但用例报错时，hvigor 依然是成功的。

## 9. 服务端联调 SOP

手机上任何"连不上"都按这个顺序查，效率最高：

```powershell
# 1. 服务端起没起
curl.exe -u opencode:<密码> http://127.0.0.1:4096/api/info

# 2. 局域网是否可达（换成电脑实际 IP）
curl.exe -u opencode:<密码> http://192.168.2.11:4096/api/info

# 3. 手机与电脑是否同网段、路由器是否开了 AP 隔离
# 4. 火绒/安全软件是否拦了入站 4096
# 5. 客户端是否配置了明文 HTTP 白名单
# 6. 服务端是否配了模型 provider（否则 F07 一定失败）
```

`401` 是密码错，`连接被拒` 是端口/防火墙，`无可用模型` 是 provider 没配，`2300997 Cleartext traffic not permitted` 是网络策略拦了明文——四类错误提示必须区分开，否则用户无法自救。

### 明文 HTTP 策略是怎么定的（可复验）

`@ohos.net.http` 在 HarmonyOS 7.0 / API 26 上**默认就允许明文**。这个结论和这条链路的可信度是实测出来的，不是查文档猜的：

| 状态 | 手机上的结果 |
|---|---|
| 无 `network_config.json` | `401`（打到了服务端，只是没带认证）→ 默认放行 |
| `base-config.cleartextTrafficPermitted: false` | 失败，`2300997 Cleartext traffic not permitted` → 配置**确实被读取** |
| `base-config.cleartextTrafficPermitted: true` | `401` → 恢复 |

复验方法：写一个 ohosTest 用例用 `@ohos.net.http` 请求 `http://<PC-IP>:4096/api/info`，然后

```powershell
$HDC = "D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
"D:\DevEco Studio\tools\hvigor\bin\hvigorw.bat" --mode module -p module=entry@ohosTest -p product=default assembleHap --no-daemon
& $HDC install -r entry\build\default\outputs\ohosTest\entry-ohosTest-signed.hap
& $HDC shell "aa test -b com.lobing.opencodeharmony -m entry_test -s unittest OpenHarmonyTestRunner -s class <套件名> -s timeout 40000"
```

`aa test` 在锁屏状态下也能跑，这是目前唯一能自动验证网络策略的手段——`aa start` 会被锁屏挡住。

## 10. 风险登记簿

| 风险 | 影响 | 应对 | 何时验证 |
|---|---|---|---|
| OpenCode `/api/*` 标注 Experimental，升级即可能不兼容 | 客户端整体失效 | 服务端锁版本；客户端 API 调用集中在一层，升级只改这一层 | 每次升级 OpenCode |
| SSE 分帧（chunk 与帧不对齐、UTF-8 跨包截断） | 乱码、丢字、半帧 JSON 崩溃 | 自维护 buffer + 增量解码；用固定帧样例做单元测试 | M4 开工前 |
| Markdown 渲染无官方 ArkUI 组件 | M4 工期风险 | 第 1 天定方案（ArkWeb + markdown-it 优先） | M4 第 1 天 |
| ArkWeb 的明文策略独立于 Network Kit | 与 `base-config` 互不影响（实测 API 26 即使 `base-config=false`，ArkWeb 内 `http://` 仍放行；猜测的 `component-config` 无效） | Markdown 仅加载本地 rawfile 资源并用 CSP 阻断远程资源；不依赖 `component-config` | M4 第 1 天已实测 |
| PC 的局域网 IP 会变 | 用户改配置才能连 | 地址是用户设置项，不在代码里写死 | M1-3 |
| 手机若非 HarmonyOS 7 / API 26 | 装不上 | 先确认系统版本；本机只有一套 API 26 SDK | M0 收尾 |
| 本机 CLI 构建受沙箱/npm 网络限制 | 无法在自动化里跑 CI | 构建交 DevEco 或本机终端；GitHub Actions 不做 HarmonyOS 编译 | 持续 |

## 11. 文档职责

| 文件 | 管什么 | 更新时机 |
|---|---|---|
| `README.md` | 对外门面：是什么、怎么跑 | 环境/命令变化时 |
| `AGENTS.md` | 硬事实与规则：SDK 版本、服务端契约、平台坑、开发规则 | 发现新事实/坑位时 |
| `docs/WORKFLOW.md` | 阶段、循环、门禁、风险 | 阶段切换时 |
| `docs/ROADMAP.md` | 下一阶段路线图、V1.1 任务板、鸿蒙 PoC、断续推进接力工作流 | 开始/继续 V1.1+ 任务、每次推进后更新任务板与进度日志 |
| `docs/PRD_V1.1.md` | V1.1 产品需求与交互流程冻结：信息架构、页面线框、状态/错误文案、冻结决策与验收映射 | V1.1 交互或范围变化时（需在 ROADMAP §9 记录） |
| `docs/POC_V1.1.md` | Sprint 1 鸿蒙能力 PoC 参考来源、实测数据、URI 权限结论与回退方案 | 完成 V1.1-02 ~ V1.1-05 每项 PoC 时追加 |
| `docs/GOAL_TEMPLATE.md` | Goal（目标）模板：四要素、A/B/C 三套模板、本仓库默认边界与自检清单 | 接力方式或默认边界变化时 |
| `.minimax/hooks.json` | 项目级 Hook 门禁：SessionStart 上下文注入、PreToolUse 提交前拦截、Stop 收工自检 | 改门禁规则或事件时（改后需在 设置 → 钩子 → 项目 重新打开开关） |
| `docs/CONVENTIONS.md` | 命名、版本、目录、分支 | 规范变化时 |
| `CHANGELOG.md` | 每个版本发生了什么 | 每次发布 |

一句话原则：**事实进 AGENTS.md，流程进 WORKFLOW，命名进 CONVENTIONS，阶段计划与任务板进 ROADMAP，别互相抄。**

## 12. 下一阶段（V1.1 → V2.0）

路线图、技术方案、鸿蒙文件选择/分享 PoC 清单与 **V1.1 六周任务板**见 [ROADMAP.md](./ROADMAP.md)。

- 已确认：PC Bridge 伴随服务（Q1）；6/6/8/10 周为估算基线、进度不固定（Q7）；Linux 首版只支持银河麒麟桌面 V10 SP1；V1.1 新增关于页（介绍、开发者、GitHub 链接、检查更新）。
- 断续推进规则：新对话先读 `ROADMAP.md` §4/§8/§9；有 `[~]` 先续做，否则取下一条 `[ ]`；每完成一个可验证切片立即更新任务板勾选与 §9 进度日志；未验证不得标 `[x]`；提交/推送/发版仅在用户明确要求时执行。
