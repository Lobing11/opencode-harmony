# OpenCode Harmony v1.1.0 发布说明与内测分发记录

> 状态：**已发布**（2026-12-20 22:28 CST）。Release：<https://github.com/Lobing11/opencode-harmony/releases/tag/v1.1.0>；附件 `entry-default-signed.hap`（889,980 B，SHA-256 `f4310ab8803c3a73356779004289ad8a3dd702c0678dcad84af15cb2baed08b9`）。
> 版本：`versionName = 1.1.0`，`versionCode = 1,010,000`（按 `docs/CONVENTIONS.md` 公式 `1×1,000,000 + 1×10,000 + 0×100` 计算）；`AppScope/app.json5` 已更新为 `1.1.0 / 1010000`。
> 日期：2026-12-20 · 验收与证据见 [ACCEPTANCE_V1.1.md](./ACCEPTANCE_V1.1.md) · 下载：<https://github.com/Lobing11/opencode-harmony/releases/download/v1.1.0/entry-default-signed.hap>

## GitHub Release Notes（已发布到 v1.1.0）

### Title

`v1.1.0 — PC Bridge 文件互传、设备配对与检查更新`

### Highlights

- **PC Bridge 伴随服务（Windows 11，Node.js ≥ 24，零运行时依赖）**：HTTPS 自签证书 + 指纹固定，6 位配对码（5 分钟一次性、5 次错误上限）与设备令牌（Bearer，Bridge 只存哈希）；只读文件浏览 API；分片上传/断点续传、原子提交与 SHA-256 校验、Range 下载、冲突策略（保留双方/覆盖）；结构化日志不落凭据。
- **设备管理**：首页 `[设备]` 配对/管理电脑（扫码或手动输入 + 证书指纹核对）、在线检测、重命名、解绑二次确认；token 仅存系统 Asset Store Kit。
- **传输中心**：串行队列、进度/速度/ETA、取消、失败重试续传、网络类错误自动重试 2 次、同名冲突四选一与批次“应用到全部”、历史与重启恢复、100MB 单文件与 20 文件批量上传/下载实测通过（SHA-256 两端一致）。
- **远程文件与保存**：电脑允许根目录只读浏览与多选下载；下载完成“保存到文件管理”，失败保留沙箱并支持系统分享导出兜底；应用内文件/相册上传与系统分享接收。
- **关于页与检查更新**：版本号运行时读取、开发者/仓库链接交给系统浏览器、GitHub Releases 最新版检查（SemVer、8 秒超时、分类错误文案、缓存与旧缓存保留、一键打开 Release 页）。

### Upgrade / Install

- 手机端：HarmonyOS 7.0 / API 26，安装 `entry-default-signed.hap`；已安装 v1.0.0 可直接覆盖安装（实测保留既有 OpenCode 服务器配置与数据）。
- 电脑端 Bridge（新增，可选）：

```powershell
# Node.js ≥ 24，无需 npm install
node bridge\src\main.ts --host 0.0.0.0 --port 4098
```

  在手机“设备 → 添加设备”使用 Bridge 控制台显示的二维码或地址/端口/6 位码完成配对（手动输入需核对证书指纹）。默认允许根目录为 `<dataDir>/files`（上传落入 `Downloads`），可用 `--roots`/`BRIDGE_ROOTS` 自定义；结构化日志默认写入 `<dataDir>/server.log`（配对二维码/码仅控制台显示）。协议见 [BRIDGE_PROTOCOL.md](./BRIDGE_PROTOCOL.md)。
- OpenCode Server（v1.0.0 行为不变）：仍由首页“服务器设置”配置（默认端口 4096）；V1.1 不改变其协议与现有配置。

### Verification

- 应用宿主单测 `scripts/test.ps1` **182/182**（127 基线 + 21 设备配对 + 22 传输 + 12 更新）；Bridge `node --test` **20/20**。
- 真机（nova 14 Ultra / OpenHarmony 7.0.0.111）· Windows 11：100MB 上传 12.5s / 下载 20.1s、20 文件批量上传与下载全部 SHA-256 一致、断网重试续传由 `.part` 3.6MB 续传完成；安全专项 38 用例通过，攻击面覆盖路径穿越/绝对路径/symlink 逃逸/越权/错误令牌/配对暴破/重复分片/校验失败/Range 越界，日志凭据扫描 0 命中；关于页版本/链接/已是最新/离线缓存/失败/重试恢复通过；v1.0.0 回归（配置/项目/会话/新建/聊天流式/Markdown/SSE 自动重连）通过。

### Known limitations

- 传输队列默认前台执行 + 可恢复队列；跨重启自动续传、暂停/继续、并发/限速留待后续版本。
- 远程文件页为只读下载选择器（重命名/新建/删除/预览留待后续版本）。
- 检查更新只展示结果与跳转 Release 页，不自动下载/安装 HAP。
- Bridge 首发支持 Windows 11；Linux 作为目标机通过后续版本评估。

## 发版执行记录（2026-12-20，用户明确授权后按 `docs/WORKFLOW.md` §7 清单执行）

| 步骤 | 状态 | 说明 |
|---|---|---|
| 1. 改版本号 | 已完成 | `AppScope/app.json5`：`versionName` → `1.1.0`，`versionCode` → `1010000`（`docs/CONVENTIONS.md` 公式 `1×1,000,000 + 1×10,000 + 0×100`） |
| 2. 重出 release 包 | 已完成 | `powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Mode release -Clean` → `entry-default-signed.hap`（889,980 B，unsigned 847,585 B） |
| 3. 提交与打 tag | 已完成 | 发版提交 `a9928cd`（`release(v1.1)`：收尾 Sprint 3 修复与发布文档，版本号升至 1.1.0）→ `main`；标注 tag `v1.1.0`（`bb10ebb`，与 `v1.0.0` 同格式）已推送 |
| 4. 创建 GitHub Release | 已完成 | 标题 `v1.1.0 — PC Bridge 文件互传、设备配对与检查更新`，Notes 取上方草稿；附件 `entry-default-signed.hap` 上传成功（889,980 B，state=uploaded），GitHub digest 与本地 SHA-256 一致 |
| 5. 内测分发 | 可选 | 未上传任何公共分发渠道 |

## 内测分发与验收记录

- 构建命令：`powershell -ExecutionPolicy Bypass -File scripts/build.ps1 -Mode release -Clean` → `entry/build/default/outputs/default/entry-default-signed.hap`（签名产物；同时生成 unsigned 包与 mapping/symbol）。
- v1.1.0 release 包复核：signed HAP 889,980 B（unsigned 847,585 B），SHA-256 `f4310ab8803c3a73356779004289ad8a3dd702c0678dcad84af15cb2baed08b9`；包内 `module.json` 为 `app.versionName 1.1.0` / `app.versionCode 1010000`；真机覆盖安装后 `bm dump` 与关于页均显示 `版本 1.1.0 (1010000)`。
- 发布后端到端复核：真机关于页点「重新检查」实际请求 GitHub Releases latest 接口，返回 `tag_name = v1.1.0`，页面显示「当前版本 1.1.0 (1010000) / ✓ 已是最新版本 / 上次检查 12-20 22:30」，确认已发布 Release 能被客户端正常发现。
- 真机安装：`hdc install -r entry-default-signed.hap` 成功，`aa start -a EntryAbility -b com.lobing.opencodeharmony` 启动正常，既有数据（OpenCode 配置/会话、设备配对、传输历史/缓存）保留。
- 发布包内容检查：ZIP 内 18 个条目（`ets/modules.abc`、`resources.index`、`resources/rawfile/markdown/*` 等）；`modules.abc` 中检索 `FilePickerPocPage`/`NetworkPocPage`/`PocNetworkPage`/`PocFileStore`/`NetworkPocService`/`BackgroundTaskService` 均为 0 命中；仅 `resources.index` 中残留未被入口引用的 PoC 文案字符串资源（不影响功能，可在后续清理）。
- PoC 调试件处理：`entry/src/main/ets/pages/FilePickerPocPage.ets`、`pages/NetworkPocPage.ets`、`services/NetworkPocService.ets`、`services/BackgroundTaskService.ets`、`storage/PocFileStore.ets` 已在文件头标注 `DEBUG-ONLY`，无路由注册、无发布入口、未进入 `modules.abc`；如需调试，按文件头注释重新在 `HomePage.pageMap` 注册并添加仅开发入口。未删除任何文件（遵守发布边界）。
- 最终测试记录：应用 `scripts/test.ps1` 182/182、Bridge `node --test` 20/20（详见 `docs/ROADMAP.md` §9 的 V1.1-20 日志与 `docs/ACCEPTANCE_V1.1.md`）。