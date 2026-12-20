# Linux Server 兼容测试（M2）

> 测试日期：2026-12-19
> 结论：**同一份客户端 HAP 无需改代码即可连接 Windows 与 Linux（银河麒麟）上的 OpenCode Server 2.6.4**。
> Windows 与 Linux 的 `/openapi.json` 字节级一致，F04–F06 的响应结构一致；差异仅来自机主路径、ID、时间戳等环境值。

## 1. 测试环境

| 角色 | 环境 | 地址 / 版本 |
|---|---|---|
| 客户端 | HarmonyOS 7.0 / API 26 真机（Nova） | `192.168.2.12`；安装 `entry-default-signed.hap`（源码 main `bc8e8e0`，应用版本仍为 0.2.0，M2 发布前未改号） |
| Windows Server | Windows 11 x64，全局 OpenCode CLI | `192.168.2.26:4096`；`opencode v2.6.4`，hostname `Hasee` |
| Linux Server | 银河麒麟桌面操作系统 V10 SP1（`KYLIN_RELEASE_ID=2503`），aarch64（飞腾 D2000），glibc 2.31，内核 5.4.18-171-generic | `192.168.2.211:4096`；全局 `opencode v2.6.4`（nvm `~/.nvm/versions/node/v20.20.2/bin/opencode`），hostname `WHO-pc` |

网络：手机、Windows、麒麟机器都在 `192.168.2.0/24`；Windows 到麒麟 SSH 22 可达，ping 2–4 ms；两端防火墙均未拦截 4096。

隔离方式：两端测试服务分别使用临时 `XDG_CONFIG_HOME` / `XDG_DATA_HOME` / `XDG_STATE_HOME` / `XDG_CACHE_HOME` 与独立的 git 样例目录，随机临时密码只存在于临时文件并已清理；麒麟机器上原有的 `127.0.0.1:49374` 共享服务与用户配置未改动。

## 2. 规范与错误结构对比

| 项目 | Windows 2.6.4 | 麒麟 2.6.4 | 结果 |
|---|---|---|---|
| `GET /openapi.json` | 200，594,416 字节，175 条路径 | 同左 | **SHA-256 完全一致**：`840653ccd99b36dafa36a88f6c56a1ed6144f7e768ee453785512c748dd68806` |
| `ServerInfo` | 必填 `version`/`pid`/`urls`/`paths`，可选 `hostname`/`capabilities` | 同左，实测字段齐全 | 一致 |
| 无认证 / 错误密码 `GET /api/info` | 401，`{"_tag":"UnauthorizedError","message":"Authentication required"}` | 同左 | 一致 |
| 不存在路由 | 404，响应体为空 | 同左 | 一致 |

## 3. F03–F06 对照

| 功能 | 接口 | Windows | 麒麟 | 结论 |
|---|---|---|---|---|
| F03 健康检查 | 真机配置页保存并测试 | M1 已验证“已连接 · v2.6.4” | **已连接 · v2.6.4**；`aa force-stop` 后冷启动自动检查仍显示已连接 | 同一 HAP 通过 |
| F04 项目列表 | `GET /api/project` | 创建会话前 `[]`；创建后返回 1 个 git 项目（字段 `id`、`canonical`、`vcs`、`time`、`sandboxes`） | 创建后同样返回该 git 项目；另外启动时多一条内部配置目录项目（见下） | 项目对象结构一致 |
| F05 会话列表 | `GET /api/session?limit=50&order=desc` | `{data: [], cursor: {previous: null, next: null}}`；创建后 `{data: [Session.Info], cursor: {previous, next}}` | 同左 | 分页与字段结构一致 |
| F06 创建会话 | `POST /api/session`，body `{"title":"M2 sample session"}` | 200，`{data: Session.Info}`；字段 `id`、`projectID`、`cost`、`tokens`、`time`（created/updated）、`title`、`location`（directory） | 同左，字段集合一致 | 一致 |

**唯一观察到的差异**：在隔离的临时配置目录下，麒麟端启动时 `location services booted directory=/tmp/m2-compare/config/opencode`，因此 `GET /api/project` 在创建会话前就多出一条 `canonical=/tmp/m2-compare/config/opencode` 的内部项目；Windows 在相同隔离设置下未出现。它不影响客户端已有的 F03，也不改变 F04 项目对象的字段结构；M3 实现项目列表时需要留意服务端可能返回内部的配置目录项目（属于服务端行为，不是平台分支逻辑）。

其他差异均为环境值：主机名、PID、`urls`、`paths.tmp`、绝对路径分隔符（Windows 反斜杠 / Linux 正斜杠）、`id` / `projectID`、时间戳、cursor。Windows 初次在仓库子目录启动时 `Session.Info` 多一个相对于仓库根目录的 `subpath` 字段；两端改为独立 git 仓库根目录启动后字段集合一致，说明它由工作目录相对仓库位置决定，与操作系统无关。

## 4. 结论与后续

- M2 验收通过：**客户端零代码改动**即可连两类服务端；未出现需要添加平台判断的问题。
- 后续 M3 按已验证的 `Project` / `Session` / `Message` schema 实现页面与业务层；完成后用同一套用例对 Windows 与麒麟服务端各回归一次。
- 复测时麒麟机器直接使用已有的全局 `opencode v2.6.4`（非交互 SSH 需写绝对路径或先 `source ~/.nvm/nvm.sh`），用临时 `XDG_*` 目录与自己的 `OPENCODE_PASSWORD` 启动独立端口，避免影响 `49374` 上的常驻服务。
