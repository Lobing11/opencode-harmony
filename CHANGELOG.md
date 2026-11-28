# Changelog

本项目的所有重要变更都记录在此文件。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)，
`versionCode` 换算规则见 [docs/CONVENTIONS.md](docs/CONVENTIONS.md#2-版本规范)。

## [Unreleased]

### Planned

- M1：连接 Windows OpenCode Server（HTTP 客户端、服务器配置页、凭据安全存储、健康检查）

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
