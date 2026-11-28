# 命名与版本规范

> 规范的目的是**消除歧义**，不是立规矩。凡是"两种写法都行"的地方，这里选一种并说明理由。

## 1. 项目名称族

同一个东西在不同系统里有不同写法，必须一一对应，不允许自创第三种。

| 场景 | 规范值 | 规则 |
|---|---|---|
| GitHub 仓库 | `opencode-harmony` | kebab-case，全小写 |
| DevEco 工程目录 | `OpenCodeHarmony` | PascalCase，**无空格、无连字符** |
| `bundleName` | `com.lobing.opencodeharmony` | 反域名，全小写 |
| 应用显示名（桌面图标） | `OpenCode Harmony` | 可含空格 |
| `vendor` | `Lobing` | 与 GitHub 账号一致 |
| 模块名 | `entry` | DevEco 默认，不自定义 |
| 产物 | `entry-default-signed.hap` | 由模块名 + 构建模式生成 |

**为什么这样定**

- `bundleName` 是应用在设备与 AppGallery 上的**唯一标识，发布后不可更改**；反域名全小写是华为的硬性要求（不能含 `-`、不能以数字开头）。
- 工程目录用 PascalCase 且不带连字符：目录名会进入构建路径与 HAP 元数据，连字符在部分工具链里会被当参数分隔符。
- 仓库名用 kebab-case 是 GitHub 生态惯例，和工程名不一致是正常现象，不是错误。

**禁止**：`OpencodeHarmony`、`opencode_harmony`、`OpenCode-Harmony`、`com.Lobing.OpenCodeHarmony`（大小写混用会导致签名与安装校验异常）。

## 2. 版本规范

### 2.1 两套号码

HarmonyOS 要求两个版本字段同时存在：

| 字段 | 类型 | 作用 | 规则 |
|---|---|---|---|
| `versionName` | 字符串 | 给人看 | 严格 SemVer `MAJOR.MINOR.PATCH` |
| `versionCode` | 正整数 | 给系统比大小 | 由 `versionName` 按公式换算，**严格单调递增** |
| `buildVersion` | 字符串 | 构建序号 | 本地留 `"1"`，正式包按构建次数递增 |

### 2.2 换算公式

```
versionCode = MAJOR × 1,000,000 + MINOR × 10,000 + PATCH × 100
```

DevEco 模板给 `1.0.0` 的默认值正是 `1000000`，本规范与之一致。

| versionName | versionCode | 场景 |
|---|---|---|
| `0.1.0` | `10000` | M0 工程骨架（当前） |
| `0.2.0` | `20000` | M1 连上服务端 |
| `0.2.1` | `20100` | M1 缺陷修复 |
| `0.3.0` | `30000` | M2 Linux 兼容 |
| `0.4.0` | `40000` | M3 项目与会话 |
| `0.5.0` | `50000` | M4 聊天与 SSE |
| `0.9.9` | `90900` | 发布前最后候选 |
| `1.0.0` | `1000000` | M5 MVP 发布 |
| `1.1.0` | `1010000` | 1.x 新功能 |

公式在 `0.9.9 → 1.0.0` 处仍然单调，不会撞号。

### 2.3 SemVer 在本项目的语义

| 位 | 何时 +1 | 例子 |
|---|---|---|
| `MAJOR` | 1.0.0 之后出现不兼容变更（数据结构、存储格式、配置项语义） | 凭据存储格式改变，老用户需重新登录 |
| `MINOR` | 完成一个里程碑 | M4 完成 → `0.5.0` |
| `PATCH` | 修缺陷、不改接口 | 修一个 SSE 截断崩溃 → `0.5.1` |

**`0.x` 阶段没有兼容承诺**，但仍然按 MINOR 递增记录阶段性成果——这样每个能装机的版本都有唯一号码可回溯。

### 2.4 预发布与分支版本

- 不写 `-beta.1` 之类的后缀：`versionName` 进系统设置与 AppGallery，后缀字符集受限，收益不抵麻烦。
- 开发中的构建直接沿用当前版本号，靠 tag 与 commit 区分，**不要**为每次本地构建改号。

### 2.5 Tag

```
v0.2.0
```

与 `versionName` 完全一致，只在 `main` 上打，只给**通过真机验收**的提交打。

### 2.6 改版本号的地方

只有一处：`AppScope/app.json5`。改完必须同步 `CHANGELOG.md`。**不要**在 `build-profile.json5` 或 `oh-package.json5` 里再写一遍版本。

## 3. 代码命名

| 类别 | 规则 | 示例 |
|---|---|---|
| 类 / 接口 / 枚举 | PascalCase，**不加 `I` 前缀** | `OpenCodeClient`、`SessionSummary`、`ConnectionState` |
| 方法 / 变量 / 参数 | camelCase | `fetchSessions()`、`serverAddress` |
| 常量 | UPPER_SNAKE_CASE | `DEFAULT_PORT = 4096` |
| 私有成员 | `private` 关键字，**不加 `_` 前缀** | `private buffer: ArrayBuffer` |
| 布尔 | `is` / `has` / `can` 前缀 | `isConnected`、`hasCredential` |
| 事件回调 | `on` + 事件名 | `onMessageDelta`、`onStreamClosed` |
| 文件名 | 与导出的主类型同名，PascalCase | `OpenCodeClient.ets` |
| 页面文件 | `<名字>Page.ets` | `ChatPage.ets`、`SettingsPage.ets` |
| 目录 | 全小写单词 | `pages` `components` `services` `network` `storage` `store` `models` `utils` |

**ArkTS 额外约束**（违反就编译报错，见 AGENTS.md 规则 1）：不用 `any` / `unknown`、不用动态属性访问、不用 Node 内置模块。

## 4. 资源命名

| 资源 | 规则 | 示例 |
|---|---|---|
| 字符串键 | snake_case，语义化 | `server_address_label`、`connect_button` |
| 颜色 | snake_case | `chat_bubble_mine` |
| 图片 | 小写 snake_case | `icon_settings.png` |

**禁止在代码里硬编码用户可见文本**，一律走 `$r('app.string.xxx')` —— 否则后续做多语言要全文重写。

## 5. 分支命名

```
main
feat/<scope>-<name>     feat/m3-session-list
fix/<scope>-<name>      fix/sse-half-frame
docs/<name>             docs/workflow
chore/<name>            chore/release-0.2.0
```

`scope` 与提交信息的 scope 保持一致，便于按模块检索历史。

## 6. 提交信息

```
<type>(<scope>): <subject>
```

- `subject` 用中文或英文均可，**同一仓库保持一致**（本项目用中文），不超过 50 字，不加句号。
- 正文写"为什么"，每条不超过 72 字符。
- 关联任务写 `Refs: M1-2`。

允许的 `type`：`feat` `fix` `docs` `refactor` `test` `build` `chore` `perf`。
允许的 `scope`：`network` `sse` `ui` `storage` `store` `models` `utils` `build` `docs` `m1`–`m5`。

## 7. 服务端术语对照

客户端代码里的命名必须与服务端 API 对齐，不要另起中文意译的英文名。

| 概念 | 代码中的名字 | 对应路由 |
|---|---|---|
| 服务端信息 | `ServerInfo` | `GET /api/info` |
| 项目 | `Project` | `GET /api/project` |
| 会话 | `Session` | `GET /api/session` |
| 提示 / 用户输入 | `Prompt` | `POST /api/session/{id}/prompt` |
| 事件流 | `ServerEvent` | `GET /api/event` |

## 8. 禁止事项

- 不提交 `build/`、`.hvigor/`、`.idea/`、`oh_modules/`、`local.properties`
- 不提交签名材料（`*.p12` `*.p7b` `*.cer`）与任何密码
- 不在代码里硬编码 PC 地址、端口、密码
- 不在日志里打印密码或 `Authorization` 头
- 不使用 `any` / `unknown` 绕过类型检查
