# Changelog

本项目的所有重要变更都记录在此文件。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)，
`versionCode` 换算规则见 [docs/CONVENTIONS.md](docs/CONVENTIONS.md#2-版本规范)。

## [Unreleased]

### Added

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

### Planned

- M1-4 凭据安全存储、M1-5 健康检查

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

[Unreleased]: https://github.com/Lobing11/opencode-harmony/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Lobing11/opencode-harmony/releases/tag/v0.1.0
