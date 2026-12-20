# V1.1 鸿蒙能力 PoC 记录

> 依据 [ROADMAP.md](./ROADMAP.md) §5.7 与决策 D4：先调研开放示例再实现，只复用许可证兼容的做法，按本机 API 26 SDK 真机实测并记录来源与结论。
> 本文件随 Sprint 1 的 V1.1-02 ~ V1.1-05 逐项追加。

---

## V1.1-02 Document/Photo Picker 选文件 → 流式复制到沙箱；100MB 不 OOM；重启后 URI 权限

- **状态**：通过（2026-12-20）
- **真机**：nova 14 Ultra（MRT-AL10），OpenHarmony 7.0.0.111（API 26），debug 签名安装，bundle `com.lobing.opencodeharmony`
- **验证方式**：应用内临时 PoC 页 `FilePickerPocPage`（入口在服务器设置页底部）+ `hdc shell uitest uiInput` 驱动系统 Picker + `hilog -x` 读取 `FilePickerPoc` 标记的结构化结果

### 1. 参考来源与借鉴结论（D4）

| 来源 | 链接 | 借鉴/结论 |
|---|---|---|
| HarmonyOS 代码工坊（华为官方开源示例 App 源码） | https://gitee.com/harmonyos_samples/sample_in_harmonyos ；介绍页 https://gitee.com/careness/sample_in_harmonyos | 确认官方推荐路线：系统预置 Picker 选文件无需申请存储权限、应用侧按“选择 → 立即读取/转存沙箱”处理；仅借鉴其组件与分层组织方式，未直接拷贝源码 |
| 官方文档《选择用户文件》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/select-user-file | Picker 返回的 URI 默认是**临时只读权限**；持久化需走 FilePicker 永久授权流程；`DocumentViewPicker(context) + DocumentSelectOptions` 写法与 API 26 一致 |
| 官方文档《用户文件URI介绍》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/user-file-uri-intro | 文档 URI 形如 `file://docs/storage/Users/currentUser/<relative_path>/name`，媒体 URI 形如 `file://media/Photo/<id>/IMG_.../name.jpg`；不解析 URI 片段写业务逻辑 |
| 官方文档《授权持久化》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/file-persistpermission | `fileShare.persistPermission` 需要 `ohos.permission.FILE_ACCESS_PERSIST`，持久化授权主要面向 2in1 等设备；手机端不作为依赖 |
| 官方文档《使用Picker选择媒体库资源》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/photoaccesshelper-photoviewpicker | `PhotoViewPicker` / `PhotoSelectOptions` 用法；SDK 声明注释说明 `photoUris` 具有永久授权（供 `photoAccessHelper` 使用） |
| 用户提供的官方示例（DocumentViewPickerComponent / CameraPicker） | 本对话输入 | 确认 `new picker.DocumentViewPicker(context)` + `DocumentSelectOptions` 的标准调用；CameraPicker 不属于 V1.1-02 范围，未使用 |
| 本机 API 26 SDK 声明（真值来源） | `D:\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.file.picker.d.ts`、`@ohos.file.fs.d.ts`、`@ohos.file.photoAccessHelper.d.ts`、`@ohos.fileshare.d.ts`、`@ohos.hidebug.d.ts`、`@ohos.security.cryptoFramework.d.ts` | 所有方法签名、返回类型与 `@throws` 错误码以本机 SDK 为准 |

### 2. 新增代码（PoC 切片）

| 文件 | 作用 |
|---|---|
| `entry/src/main/ets/services/FileImportService.ets` | 流式复制核心：固定 1 MiB 缓冲区循环 `readSync` / `writeSync`，每块 `await` 让出 UI 事件循环；边读边用 `cryptoFramework.createMd('SHA256')` 计算源哈希；复制完成后再次流式计算目标哈希并比对；`hidebug.getPss()` 采样（约每 300ms 与结束）；`createSyntheticFile` 生成 100MB 确定性测试文件；`probeUriAccess` 探测 URI 可读性并返回错误码/文案 |
| `entry/src/main/ets/storage/PocFileStore.ets` | preferences 保存最近一次 Picker URI（仅用于重启后权限探测） |
| `entry/src/main/ets/pages/FilePickerPocPage.ets` | PoC 页面：文档/图片 Picker 复制、仅记录 URI、重新探测、100MB 合成测试、清除记录；结果同时显示在页面与 hilog（tag `FilePickerPoc`） |
| `entry/src/main/ets/pages/ServerConfigPage.ets`、`HomePage.ets` | 临时 PoC 入口按钮与路由注册（V1.1-13 落地真实上传入口时移除/替换） |
| `entry/src/main/ets/utils/Hex.ets`、`FileSize.ets` | 哈希十六进制与字节/进度格式化纯函数，host 单测覆盖 |
| `entry/src/test/FileImport.test.ets` | 3 条 host 单测；单测总数 124 → 127，全部通过（`scripts/test.ps1`） |

### 3. API 26 实测要点

- `DocumentViewPicker(context).select(options)`（`maxSelectNumber = 3`）返回 `Array<string>`，本次 URI 形如 `file://docs/storage/Users/currentUser/<percent-encoded>.pdf`（中文文件名 percent-encoded）。
- `new photoAccessHelper.PhotoViewPicker()` + `PhotoSelectOptions { MIMEType: IMAGE_TYPE, maxSelectNumber: 1 }` 返回 `result.photoUris`，本次形如 `file://media/Photo/<id>/IMG_<digits>_<seq>/IMG_<timestamp>.jpg`。
- 两种 URI 都可直接交 `fileIo.openSync(uri, READ_ONLY)`，`fileIo.statSync(fd).size` 可取大小；无需声明任何存储/相册权限，实测直接拉起 Picker 并读到所选文件。
- 顺序分块读：不传 `offset` 时 `readSync(fd, buf, { length })` 从当前文件位置读取并推进；最后不足一块时用 `buf.slice(0, n)` 精确写出，`writeSync` 返回实际写入字节数。
- `cryptoFramework.createMd('SHA256')` 接受 `{ data: Uint8Array }`（用 `new Uint8Array(buffer, 0, n)` 限定有效长度），`digestSync().data` 为 `Uint8Array`。
- `hidebug.getPss()` 返回 `bigint`，单位 KB（按 SDK 注释）。
- 在页面异步方法中每 1 MiB 块 `await` 一次 `setTimeout(0)` 让出 UI 事件循环；100MB 复制耗时约 250–260ms（超过 UI 帧间隔），期间未出现 ANR/崩溃。多选：`maxSelectNumber = 3` 实测一次选 2 个文件，返回 2 个 URI，逐文件依次复制并各自校验通过。

### 4. 实测数据

| 测试 | 来源 | 字节数 | 耗时 | PSS 前 / 峰 / 后（KB） | SHA-256 源=目标 |
|---|---|---|---|---|---|
| 合成 100MB 文件生成 | `filesDir/poc_synthetic/synthetic_100mb.bin` | 104,857,600 | 226 ms | 48,728 / 52,193 / 52,193 | 生成哈希 `b1f80f24…080c9287` |
| 合成 100MB 流式复制 | 沙箱 → 沙箱（与 Picker 复制同一例程） | 104,857,600 | 260 ms | 52,201 / 54,980 / 54,980 | 一致；目标大小 104,857,600 |
| 文档 Picker 流式复制 | DocumentViewPicker 选 PDF（10.98 MB） | 10,978,544 | 61 ms | 52,356 / 54,057 / 54,057 | 一致；目标文件存在且大小一致 |
| 图片 Picker 流式复制 | PhotoViewPicker 选 JPG（2.32 MB） | 2,320,567 | 41 ms | 46,203 / 51,573 / 51,573 | 一致；目标文件存在且大小一致 |
| 文档 Picker 大文件流式复制 | DocumentViewPicker 选「下载」目录 79.37 MB PDF | 79,373,193 | 250 ms | 53,237 / 58,383 / 58,383 | 一致；目标大小 79,373,193 |
| 文档 Picker 多选（2 项） | 10.98 MB PDF + 362 B 文件，`DOC_PICK count=2` | 10,978,544 / 362 | 68 ms / 24 ms | 44,170→49,084 / 48,648→51,272 | 两个文件分别一致 |

结论：复制 100MB 文件时 PSS 增量约 2.8 MB（1 MiB 缓冲 + 哈希上下文）；经 Picker 选 79.37MB 复制时 PSS 增量约 5.1 MB；均未触发 OOM、未崩溃。内存基线 44–53 MB 为应用自身进程占用。

### 5. 重启后 URI 权限（实测）

| 场景 | URI 类型 | 结果 | 证据（hilog `FilePickerPoc`） |
|---|---|---|---|
| 选择后立即（同进程） | 文档 | 可读（读前 16 字节） | `URI_PROBE stage=immediately_after_pick accessible=true bytesRead=16` |
| 按 Home 退到后台 3 秒 / 60 秒后回前台（同进程，未杀） | 文档 | **可读**（两次；60 秒后进程仍为同一 PID） | `URI_PROBE stage=manual_probe accessible=true bytesRead=16` |
| `aa force-stop` 后冷启动（新进程） | 文档 | **不可读**：`err=13900001 Operation not permitted` | `URI_PROBE stage=page_appear accessible=false err=13900001` |
| `aa force-stop` 后冷启动（新进程） | 媒体（PhotoViewPicker） | **可读**（读 16 字节） | `URI_PROBE stage=page_appear accessible=true bytesRead=16` |

结论：
- **DocumentViewPicker 是临时只读授权**：同进程内有效（含切后台再回前台），进程结束后失效（13900001），与官方“临时权限”描述一致；本机以**进程存活**为边界。
- **PhotoViewPicker 媒体 URI 在本机重启后仍可读**（与 SDK 注释“永久授权”一致），但仍不把它当作长期文件来源（媒体可能被删除/迁移，其他系统版本行为可能不同）。
- **落地策略（与 PRD §8.2 一致）**：Picker 选择后**当次立即**流式读取并复制到沙箱（或直接流式上传，复制到沙箱作为可重试来源）；持久化的任务/记录只引用**沙箱路径**，绝不把 Picker 原始 URI 当作跨重启的读取来源；上传失败重试走沙箱副本，必要时要求重新选择。不申请 `ohos.permission.FILE_ACCESS_PERSIST`，不依赖 `persistPermission`。

### 6. 结论与后续

- **通过标准**：单选/多选可配置（`maxSelectNumber`）；100MB 大文件流式复制不 OOM；重启后 URI 权限行为明确。全部满足。
- **实现建议**：正式服务沿用 1 MiB 固定缓冲 + 逐块处理 + 边读边算 SHA-256；是否把复制循环移入 taskpool/Worker 留给 V1.1-05 网络流式上传实测决定（当前 UI 线程分块让出方案在本 PoC 下未卡顿）。
- **回退方案**：若特定设备 Picker 不可用或被策略限制，保留应用内选择入口并给出明确错误提示，不影响 P0。
- **构建**：`scripts/build.ps1` 通过；新增 ArkTS 告警均为 `@throws` SDK 调用的 “Function may throw exceptions” 类提示（与既有 `ServerPreferences` 同类基线告警一致）。
- **后续任务**：V1.1-03 系统分享接收与保存到文件管理（已完成）；V1.1-04 后台/锁屏传输；V1.1-05 HTTP 流式上传/下载、WebSocket、TLS/证书校验。

---

## V1.1-03 系统分享接收（文件管理/相册 → 本应用）与保存到文件管理

- **状态**：通过（2026-12-20）
- **真机**：nova 14 Ultra（MRT-AL10），OpenHarmony 7.0.0.111（API 26），debug 签名安装，bundle `com.lobing.opencodeharmony`
- **验证方式**：PoC 页 `FilePickerPocPage`（新增“系统分享接收结果”卡片与“保存测试文件到文件管理（2MB）”按钮）+ `hdc shell uitest` 驱动系统界面 + `hilog -x` 读取 `FilePickerPoc` 结果

### 1. 参考来源与借鉴结论（D4）

| 来源 | 链接 | 借鉴/结论 |
|---|---|---|
| 官方文档《应用内处理分享内容》（Share Kit 目标应用） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/share-interface-description | 用 UIAbility 接收分享：在 `onCreate` / `onNewWant` 取 Want，调 `systemShare.getSharedData(want)` 解析；`module.json5` 的 `skills` 设 `actions: ["ohos.want.action.sendData"]`，`uris` 穷举支持的数据类型 |
| 官方 FAQ《分享的时候，如何获取精准的 UTD 类型？》 | https://harmonyosdev.csdn.net/694a62ffbf6b0e4b285dbe44.html | `skills.uris` 必须用 `utd`（`type` 不用于 Share Kit 匹配），支持全部数据类型需声明 `general.object`；`general.file` 属于 `general.entity` 分支，不能覆盖所有文件类型 |
| 华为开发者论坛《分享至应用在哪配置》 | https://developer.huawei.com/consumer/cn/forum/topic/0201227784096931106 | `skills` 配置写法；`maxFileSupported` 为单次最多接收文件数；`scheme: "file"` 为预留字段照写即可 |
| 官方文档《保存用户文件》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/save-user-file | `DocumentViewPicker.save(DocumentSaveOptions)` 拉起系统保存界面并返回保存 URI；应用再向该 URI 写入内容 |
| 官方文档《用户文件URI介绍》 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/user-file-uri-intro | 保存返回 `file://docs/storage/Users/currentUser/...` 文档 URI |
| 鸿蒙代码工坊（官方开源示例） | https://gitee.com/harmonyos_samples/sample_in_harmonyos | 参考其“系统入口 + 应用沙箱处理”的组织方式；本任务未直接拷贝代码 |
| 本机 API 26 SDK 声明 | `hms/ets/api/@hms.collaboration.systemShare.d.ts`（`getSharedData` / `SharedData` / `SharedRecord`）、`@ohos.file.picker.d.ts`（`DocumentSaveOptions` / `save`）、`toolchains/modulecheck/module.json`（`skills.uris` schema：`scheme` / `utd` / `maxFileSupported`） | 所有签名与字段以本机 SDK 为准 |

### 2. 新增/修改代码（PoC 切片）

| 文件 | 作用 |
|---|---|
| `entry/src/main/ets/services/ShareReceiveService.ets` | `handleSharedWant(want, context)`：仅处理 `ohos.want.action.sendData`；`systemShare.getSharedData(want)` → 遍历 `SharedRecord`；有 `uri` 时用 `copyUriToSandbox` 立即流式复制到 `filesDir/poc_share/` 并做 SHA-256 校验；纯文本记录只记录长度；结果通过监听器发布（冷启动时保留 pending 结果） |
| `entry/src/main/ets/services/FileImportService.ets` | 新增 `writePathToUri(sourcePath, destUri, label, onProgress)`：以 `READ_WRITE \| TRUNC` 打开保存选择器返回的 URI，1 MiB 分块流式写入并算 SHA-256，写完后再通过 `sha256OfFile(destUri)` 读回目标哈希校验 |
| `entry/src/main/ets/entryability/EntryAbility.ets` | `onCreate` 与 `onNewWant` 把 `sendData` 的 Want 交给 `ShareReceiveService`；普通启动不受影响 |
| `entry/src/main/ets/pages/HomePage.ets` | 注册分享结果监听；收到分享（冷启动 pending 或运行中 onNewWant）后自动压栈 `PocFilePickerPage` 展示结果 |
| `entry/src/main/ets/pages/FilePickerPocPage.ets` | 新增“系统分享接收结果”卡片与“保存测试文件到文件管理（2MB）”按钮；`SHARE_*` / `SAVE_*` 日志输出到 hilog `FilePickerPoc` |
| `entry/src/main/module.json5` | `EntryAbility` 新增第二个 skill：`actions: ["ohos.want.action.sendData"]`；`uris` 声明 `general.object`、`general.file`、`general.image`、`general.video`、`general.audio`、`general.text`（均 `scheme: "file"`、`maxFileSupported: 20`） |
| `entry/src/main/resources/base/element/string.json` | `poc_share_label` / `poc_share_none` / `poc_save_button`，并更新 `poc_subtitle` |

未新增 host 单测（本任务为平台 PoC）；单测基线 127/127 通过。

### 3. API 26 实测要点

- **保存**：`new picker.DocumentViewPicker(context).save(options)`，`options.newFileNames = ["poc_save_<时间戳>.bin"]`，系统弹出“选择路径”保存界面（默认 Download，可新建文件夹），确认后返回 `Array<string>`（1 个 URI：`file://docs/storage/Users/currentUser/Download/poc_save_<时间戳>.bin`）；取消时返回空数组。无需任何存储权限。
- **写入保存 URI**：`fileIo.openSync(uri, OpenMode.READ_WRITE | OpenMode.TRUNC)` 可直接写入；写完后 `fileIo.openSync(uri, READ_ONLY)` 仍可读回（同进程），据此做目标 SHA-256 校验。
- **分享接收**：`skills` 的最小可用配置是 `actions: ["ohos.want.action.sendData"]` + `uris[].utd`；实测**必须声明 `general.object`** 才能匹配文件管理分享的任意文件（如 `.bin`）；仅声明 `general.file` 时相册图片可匹配（`general.image`），但文件管理分享不显示本应用。
- 分享传入记录：`systemShare.SharedData.getRecords()` → `SharedRecord { utd, uri?, title?, content?, label?, description? }`；实测 `want.type` 为空串；文件记录 `utd` 可能是 Host 判定的具体/动态类型（如 `.bin` 得到 `com.huawei.hmos.health.bin`），`title` 为文件名；图片记录 `utd=general.jpeg`、`uri=file://media/Photo/...`。
- 分享拉起行为：本应用未在前台时经 `onCreate` 收到 Want（新进程 36099）→ 解析 → 转存 → 首页监听器自动打开 PoC 页；本应用进程存活时走 `onNewWant`（代码路径，未单独实测）。

### 4. 实测数据

| 测试 | 输入 | 结果 | 证据（hilog `FilePickerPoc` / 文件系统） |
|---|---|---|---|
| 保存 2MB 文件到文件管理 | 应用内合成 `poc_save_<ts>.bin`，2,097,152 B，SHA-256 `15d80ba3…c32195` | 系统保存面板确认后返回 1 个 URI；写入 2,097,152 B，耗时 40 ms，PSS 峰值 52,116 KB，`hashMatched=true` | `SAVE_SRC_CREATED ... bytes=2097152`；`SAVE_PICKER count=1`；`SAVE_DONE ... written=2097152 elapsedMs=40 hashMatched=true`；设备 `/storage/media/100/local/files/Docs/Download/poc_save_<ts>.bin` 大小 2,097,152；文件管理“最近”页显示 2.10 MB |
| 相册 → 分享到本应用 | 图库照片（2,320,567 B） | 收到 1 条记录：`action=ohos.want.action.sendData`、`type=`、`utd=general.jpeg`、`uri=file://media/Photo/...`；复制 2,320,567 B，耗时 40 ms，`hashMatched=true` | `SHARE_WANT action=ohos.want.action.sendData type=`；`SHARE_PARSED count=1`；`SHARE_COPY_DONE ... bytes=2320567 elapsedMs=40 pssPeakKb=... hashMatched=true`；页面自动显示分享接收结果 |
| 文件管理 → 分享到本应用 | 文件管理“最近”长按 `poc_save_<ts>.bin` → 分享 → 全部 → 下滑找到 OpenCode Harmony | 收到 1 条记录：`utd=com.huawei.hmos.health.bin`、`title=poc_save_<ts>.bin`、`uri=file://docs/storage/Users/currentUser/Download/poc_save_<ts>.bin`；复制 2,097,152 B，耗时 185 ms，`hashMatched=true` | `SHARE_PARSED count=1`；`SHARE_COPY_START ... utd=com.huawei.hmos.health.bin ...`；`SHARE_COPY_DONE ... bytes=2097152 elapsedMs=185 hashMatched=true`；页面自动显示结果 |

关键发现：初始 `skills` 只声明 `general.file` / `general.image` / `general.video` / `general.audio` / `general.text` 时，相册图片分享**会**显示并接收成功，但文件管理分享 `.bin` 时在"全部分享方式"完整列表里**找不到** OpenCode Harmony；在 `uris` 增加 `{ "scheme": "file", "utd": "general.object", "maxFileSupported": 20 }` 后，文件管理分享即出现本应用并可成功接收。V1.1-13 正式实现必须保留 `general.object`。

### 5. 结论与后续

- **通过标准**：文件管理与相册均可分享到本应用并拿到文件 URI 完成转存；接收文件可保存到用户选择的文件管理目录，重名与权限由系统选择器处理。全部满足（保存取消路径已编码但未单独实测）。
- **落地建议**：分享接收只在 `onCreate` / `onNewWant` 解析 `sendData`，**立即**把每条 `uri` 流式复制到沙箱并校验（不把分享 URI 当长期来源）；保存走 `DocumentViewPicker.save` + `writePathToUri`，失败时保留沙箱文件并用系统分享/导出兜底（PRD §6.6、§8.3）。
- **回退方案**：若个别设备/系统版本分享面板不展示本应用，保留应用内“上传”入口（DocumentViewPicker/PhotoViewPicker，已在 V1.1-02 验证）。
- **后续任务**：V1.1-04 后台/锁屏传输、通知权限、保活边界与失败回退；V1.1-05 HTTP 流式上传/下载、WebSocket、TLS/证书校验。

---

## V1.1-04 后台/锁屏传输、通知权限、保活边界与失败回退方案

- **状态**：通过（2026-12-20）。长时任务 + 通知权限 + 后台/熄屏存活实测、纯前台对照组冻结/恢复与降级方案均已完成；通知栏截图与权限拒绝降级分支未在真机单独触发（见 §4 说明）。
- **真机**：nova 14 Ultra（MRT-AL10），OpenHarmony 7.0.0.111（API 26），debug 签名安装，bundle `com.lobing.opencodeharmony`

### 1. 参考来源与依据（D4）

| 来源 | 链接/位置 | 借鉴/结论 |
|---|---|---|
| 本机 SDK 声明 | `openharmony/ets/api/@ohos.resourceschedule.backgroundTaskManager.d.ts` | `BackgroundMode.DATA_TRANSFER`（枚举值 1）；`startBackgroundRunning(context, bgMode, wantAgent): Promise<void>`（需 `ohos.permission.KEEP_BACKGROUND_RUNNING`）；`stopBackgroundRunning(context): Promise<void>`；注释：成功后有持续任务通知；DATA_TRANSFER 任务若超过 10 分钟未更新进度或低速传输会被系统取消，进度通知需为 live view |
| 本机 SDK 声明 | `openharmony/ets/api/@ohos.notificationManager.d.ts` | `isNotificationEnabled()`、`requestEnableNotification(context: UIAbilityContext)`；用户拒绝后系统不再允许再次弹出授权框（需引导去通知设置），用于降级判断 |
| 本机 SDK module schema | `openharmony/toolchains/modulecheck/module.json` | `backgroundModes` 枚举含 `dataTransfer`；权限声明支持 `reason` / `usedScene` |
| HarmonyOS 开发者社区文章《多任务处理：后台运行与进程间通信(IPC)》 | https://harmonyosdev.csdn.net/6a3d003210ee7a33f2826da1.html | 长时任务（Continuous Task）适用于用户可感知的持续任务（如大文件下载），需声明 `backgroundModes` 与 `KEEP_BACKGROUND_RUNNING`；临时任务 `requestSuspendDelay` 仅用于短暂收尾 |
| 鸿蒙代码工坊（官方开源示例） | https://gitee.com/harmonyos_samples/sample_in_harmonyos | 参考工程组织约定；本任务未直接拷贝代码 |

### 2. 新增/修改代码（PoC 切片）

| 文件 | 作用 |
|---|---|
| `entry/src/main/ets/services/BackgroundTaskService.ets` | `isNotificationEnabled` / `ensureNotificationPermission`（检查并在未开启时调 `requestEnableNotification`）；`startDataTransferContinuousTask`（`wantAgent.getWantAgent` + `backgroundTaskManager.startBackgroundRunning(context, DATA_TRANSFER, agent)`）；`stopDataTransferContinuousTask`；失败以结构化结果返回 |
| `entry/src/main/module.json5` | `requestPermissions` 新增 `ohos.permission.KEEP_BACKGROUND_RUNNING`（含 reason/usedScene）；`EntryAbility` 新增 `backgroundModes: [`dataTransfer`]` |
| `entry/src/main/ets/pages/FilePickerPocPage.ets` | 新增“后台传输 60 秒（开启长时任务）”与“后台传输 30 秒（不开启长时任务）”按钮、状态区与 `BG_*` 日志：每秒向 `filesDir/poc_bg/` 写入 256 KB 并记录 `BG_TICK`；若通知未授权或长时任务启动失败则记录 `BG_FALLBACK foregroundOnly ...` 并按纯前台循环继续 |
| `entry/src/main/resources/base/element/string.json` | `permission_keep_background_reason`、`poc_bg_label` / `poc_bg_none` / `poc_bg_continuous` / `poc_bg_plain` |

### 3. 已实测结果（2026-12-20）

| 测试 | 操作 | 结果 | 证据（hilog `FilePickerPoc`） |
|---|---|---|---|
| 通知权限申请 | 点击“后台传输 60 秒（开启长时任务）”首次运行 | 系统弹出“允许 OpenCode Harmony 向你发送通知？”对话框；点“允许”后权限由关变开 | `BG_NOTIF_PERM before=false after=true err=0 msg=` |
| 长时任务启动 | 通知授权后立即申请 DATA_TRANSFER | 启动成功（started=true，错误码 0） | `BG_TASK_START_API_OK mode=DATA_TRANSFER`；`BG_TASK_START started=true err=0 msg=` |
| 后台 + 锁屏存活 | 点击后按 Home 退后台，再按 Power 熄屏 35 秒，随后 `power-shell wakeup` | 熄屏/后台期间每秒持续写入，tick 连续无中断（tick 38/60 于 13:01:39 至 tick 55/60 于 13:01:56，间隔约 1.00–1.08 秒） | `BG_TICK mode=continuous task=true tick=38/60 elapsedMs=63303 bytes=9961472` … `tick=55/60 elapsedMs=80584 bytes=14417920` |
| 完整 60 tick | 等循环结束 | 60 个 tick 全部完成，共写入 15,728,640 B；随后停止长时任务 | `BG_LOOP_DONE mode=continuous task=true ticks=60 elapsedMs=86699 bytes=15728640 fileSize=15728640 extraMs=26699`（extraMs 含首次通知授权等待约 26 秒）；`BG_TASK_STOPPED` |

### 4. 对照组（不开启长时任务）与边界结论

| 测试 | 操作 | 结果 | 证据（hilog `FilePickerPoc`） |
|---|---|---|---|
| 纯前台对照组 | 点击“后台传输 30 秒（不开启长时任务）”，2 秒后按 Home 退后台 12 秒，再回到前台 | 后台期间 JS 循环被冻结：tick 6 于 13:58:14.808 结束（elapsedMs=5043）后不再推进；约 20 秒后回前台立即恢复 tick 7（13:58:34.996，elapsedMs=25231），随后每 ~1 秒继续 | `BG_TASK_START skipped mode=foregroundOnly`；`BG_TICK ... tick=6/30 elapsedMs=5043` → `tick=7/30 elapsedMs=25231` |
| 对照组完成 | 等待 30 tick 结束 | 30 tick 完成，写入 7,864,320 B；总耗时 49,316 ms，比预期 30,000 ms 多 19,316 ms（即后台冻结造成的空洞） | `BG_LOOP_DONE mode=foregroundOnly task=false ticks=30 elapsedMs=49316 bytes=7864320 extraMs=19316` |

边界结论：
- **无长时任务**：应用退后台后 JS 定时器被系统挂起，传输停止；回到前台后恢复，`elapsedMs` 出现与后台时长相当的空洞（本轮约 19 秒）。因此 V1.1 的“前台传输 + 可恢复队列”兜底必须依赖前台提示与恢复时从 offset 续传。
- **有 DATA_TRANSFER 长时任务**：按 Home 退后台并熄屏 35 秒期间每秒持续写入（tick 38–55 连续），验证了后台/锁屏保活路径；系统会在长时任务启动后显示持续任务通知（需通知权限）。
- **限制（SDK 注释）**：DATA_TRANSFER 超过 10 分钟未更新进度或传输速率过低会被系统取消；传输期间需持续更新进度/通知。
- **降级路径（代码已实现，未在真机单独触发拒绝/失败）**：通知权限未授予或 `startBackgroundRunning` 失败时记录 `BG_FALLBACK foregroundOnly ...`，自动降级为前台循环；正式实现按 PRD §6.6 / D7 提示用户保持前台并在回到前台时恢复队列。
- **未单独采集**：长时任务运行时的通知栏通知截图（通知授权弹窗与授权结果已实测）；权限拒绝场景（系统只允许弹一次授权框，需要用户在设置中开启）。

### 5. 阻塞与解除

- 熄屏测试后设备进入锁屏；`uitest` 上滑/底部手势均未能解锁，`aa start` 报 `10106102 device screen is locked`（开发者模式无法自动解锁）。
- 已请用户手动解锁（2026-12-20 13:57）后继续完成对照组测试；任务解除阻塞。

### 6. 结论

- V1.1-04 通过：通知权限申请（弹窗→允许）、DATA_TRANSFER 长时任务启停、后台+熄屏 35 秒持续运行、纯前台后台冻结与恢复边界均已真机验证；降级分支代码已实现。
- 落地建议：正式传输（V1.1-12/V1.1-13）在通知已开启且 `startBackgroundRunning` 成功时使用 DATA_TRANSFER 长时任务并周期性更新进度通知；否则前台传输 + 可恢复队列（按已确认 offset 续传），并在后台返回时刷新任务状态。

---

## V1.1-05 HTTP 流式上传/下载/取消、WebSocket、自签名 TLS/证书校验

- **状态**：通过（2026-12-20）。自签名 TLS 通过 `HttpRequestOptions.caPath` 在真机校验成功，**无需回退到应用层 AEAD 加密**。
- **真机**：nova 14 Ultra（MRT-AL10），OpenHarmony 7.0.0.111（API 26），debug 签名安装，bundle `com.lobing.opencodeharmony`
- **测试环境**：
  - 测试服务器 `scripts/poc/v1105-server.mjs`（仅测试脚手架，不进入 App 代码）：Node v24.14.1（DevEco 自带），零第三方依赖；HTTP 4210 提供 `/hello`、`/download?bytes=&chunk=&interval=`（按块限速可中止）、`PUT /upload?id=&offset=&total=`、`GET /upload/result?id=`（累计 SHA-256）、`GET /cert.pem`、WebSocket `/ws` 文本回显；HTTPS 4443 提供 `/hello`。
  - 证书：OpenSSL 3.5.9 生成自签名 PEM，`CN=127.0.0.1`，SAN `IP:127.0.0.1,DNS:localhost`，`basicConstraints=critical,CA:TRUE`，有效期 2 天，仅测试用（不入库）。
  - 连接方式：`hdc rport tcp:4210 tcp:4210` 与 `hdc rport tcp:4443 tcp:4443` 把设备回环端口转发到 PC 测试服务器；`NetworkPocPage` 由用户输入地址/端口（提供“填入回环地址 127.0.0.1”按钮），代码不硬编码 PC 地址。

### 1. 参考来源（D4）

| 来源 | 链接/位置 | 借鉴/结论 |
|---|---|---|
| 本机 SDK 声明 | `openharmony/ets/api/@ohos.net.http.d.ts` | `requestInStream(url, options): Promise<number>`；事件 `on('dataReceive', Callback<ArrayBuffer>)`、`on('dataReceiveProgress', Callback<DataReceiveProgressInfo>)`；`destroy(): void` 中断请求；`HttpRequestOptions.caPath`（沙箱映射路径，支持 `.pem`）、`caData`（≤8000 字节、仅一个证书）、`certificatePinning`（`publicKeyHash` + `hashAlgorithm: 'SHA-256'`）、`remoteValidation` |
| 本机 SDK 声明 | `openharmony/ets/api/@ohos.net.webSocket.d.ts` | `webSocket.createWebSocket()`；`connect(url, options?): Promise<boolean>`；`on('open'/'message'/'close'/'error')`；`send(string \| ArrayBuffer)`；`WebSocketRequestOptions.caPath`（PEM）与 `skipServerCertVerification` |
| 官方文档《HTTP 数据请求》（V5，检索结果转述） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides-V5/http-request-V5 | `requestInStream`、`on('dataReceive')`、`destroy()` 等接口表与 INTERNET 权限要求 |
| 官方文档《Network Kit 简介》（V5，检索结果转述） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides-V5/net-mgmt-overview-V5 | HTTP / WebSocket / 网络管理的模块边界与权限清单 |
| 鸿蒙代码工坊（官方开源示例） | https://gitee.com/harmonyos_samples/sample_in_harmonyos | 工程组织方式参考；未直接拷贝代码 |

### 2. 新增/修改代码（PoC 切片）

| 文件 | 作用 |
|---|---|
| `scripts/poc/v1105-server.mjs` | 上述本地测试服务器（HTTP 流式下载限速/中止、分块上传 + offset 校验 + SHA-256、WebSocket 回显、自签名 HTTPS、证书下载） |
| `entry/src/main/ets/services/NetworkPocService.ets` | `streamDownload`（`requestInStream` + `on('dataReceive')` 写入沙箱文件，按 `cancelAfterBytes` 调 `request.destroy()`；`NET_DL_*` 日志与 PSS 采样）；`streamUploadChunked`（512KB 顺序 PUT，边读边算 SHA-256，末尾取 `/upload/result` 对比）；`wsEcho`（open/message/close/error + 8 秒超时）；`httpsGetText`（可选 `caPath`）；`fetchCertToSandbox`（HTTP 下载 `cert.pem` 到沙箱） |
| `entry/src/main/ets/pages/NetworkPocPage.ets` | 地址与端口输入、填入回环地址按钮、8 个测试按钮、状态与结果日志（hilog tag `NetworkPoc`） |
| `entry/src/main/ets/pages/HomePage.ets`、`ServerConfigPage.ets`、`resources/base/element/string.json` | 注册 `PocNetworkPage` 路由；服务器设置页增加临时入口；新增 `netpoc_*` 文案键 |

### 3. 实测数据（2026-12-20）

| 测试 | 操作 | 结果 | 证据（hilog `NetworkPoc` / 服务器日志） |
|---|---|---|---|
| 流式下载 50MB | `requestInStream` GET `/download?bytes=52428800&chunk=65536&interval=5`，`on('dataReceive')` 逐块写沙箱 | 成功：status 200，received=52,428,800 B，耗时 12,522 ms，目标文件大小 52,428,800；PSS 峰值 94,491 KB（约 54.7MB→94.5MB→GC 回落 59.6MB，无 OOM） | `NET_DL_DONE ok=true cancelled=false status=200 received=52428800 elapsedMs=12522 pssPeakKb=94491 err=0`；服务器 `DOWNLOAD_DONE 52428800` |
| 下载中途取消 | 收到 2,097,152 B 时调用 `request.destroy()` | 请求故意被中断（await 以错误码 `2300023` 结束），记录为取消：received=2,097,152 B，耗时 552 ms；服务器端在 2,228,224 B 处中止 | `NET_DL_CANCEL_REQUEST received=2097152`；`NET_DL_CANCEL_SETTLED code=2300023`；`NET_DL_DONE ok=false cancelled=true received=2097152 elapsedMs=552`；服务器 `DOWNLOAD_ABORT 52428800 2228224` |
| 分块上传 30MB | 源文件 31,457,280 B，按 512KB/块顺序 PUT 60 次（offset/total），边读边算 SHA-256，末尾取服务端结果 | 成功：sent=serverReceived=31,457,280 B，耗时 3,250 ms，`hashMatched=true`（localSha=serverSha=`fcc32668…`） | `NET_UL_DONE ok=true cancelled=false sent=31457280 total=31457280 serverReceived=31457280 elapsedMs=3250 hashMatched=true`；服务器 `UPLOAD_CHUNK ... 31457280 complete` |
| 上传中途取消 | 发送 2,097,152 B 后停止分块循环 | 记录为取消：sent=2,097,152 B，耗时 200 ms；未继续发送与校验 | `NET_UL_CANCEL sent=2097152`；`NET_UL_DONE ok=false cancelled=true sent=2097152 elapsedMs=200` |
| WebSocket 回显 | `webSocket.createWebSocket()` → `connect(ws://127.0.0.1:4210/ws)` → `send` 文本 → 收 echo → close | 连接/打开/发送成功，收到 `echo:poc-hello-1797746893525`，耗时 38 ms；关闭 normal（code=1000） | `NET_WS_CONNECT ok=true`；`NET_WS_OPEN err=0`；`NET_WS_SEND ok=true`；`NET_WS_MESSAGE received=echo:poc-hello-1797746893525`；`NET_WS_DONE ok=true elapsedMs=38`；`NET_WS_CLOSE code=1000 reason=CLOSE_NORMAL` |
| 获取测试证书 | HTTP GET `/cert.pem` 写入沙箱 | 成功写入 1,170 字节到 `filesDir/poc_net/server_ca.pem` | `NET_CERT_FETCH ok=true bytes=1170 dest=/data/storage/el2/base/haps/entry/files/poc_net/server_ca.pem` |
| HTTPS 默认校验（自签名） | GET `https://127.0.0.1:4443/hello`，不传 `caPath` | 失败：`2300060 Invalid SSL peer certificate or SSH remote key`（默认系统 CA 校验生效） | `NET_TLS_GET useCa=false ok=false status=0 elapsedMs=27 err=2300060` |
| HTTPS `caPath` 校验 | 同上，`caPath=filesDir/poc_net/server_ca.pem` | 成功：status 200，响应体 `{"ok":true,"tls":true,...}`，耗时 27 ms | `NET_TLS_GET useCa=true ok=true status=200 elapsedMs=27 err=0 body={"ok":true,"tls":true,"msg":"hello from v1105 poc server"}` |

### 4. 结论与决策

- **流式下载/上传/取消**满足 V1.1 需求：`requestInStream` + `on('dataReceive')` 可逐块落盘；`destroy()` 可及时中断下载，但 await 会以 `2300023` 结束，调用方必须按“主动取消”处理而不是显示错误；分块 PUT（512KB/块，offset 参数）与服务端 offset 校验、逐块哈希累计可行，和 V1.1-07 的 Bridge 分片接口模型一致。
- **WebSocket**：`ws://` 连接、发送、接收、正常关闭均可用；`wss://` 自签名证书的 `WebSocketRequestOptions.caPath` 在 SDK 声明中支持，但本轮未单独实测。
- **自签名 TLS 校验可行（不降级到应用层加密）**：默认校验会以 `2300060` 拒绝自签名证书；把服务器证书 PEM（自签证书需 `CA:TRUE` 且 SAN 含访问用的 IP/域名）保存到沙箱并通过 `HttpRequestOptions.caPath` 传入即可完成校验（27ms，200）。SDK 还提供 `caData`（≤8000B）、`certificatePinning`（publicKeyHash + SHA-256）与 `remoteValidation` 可选；V1.1-08 可选用“配对时获取证书 + 指纹固定 + 运行时 caPath/证书固定”的组合。
- **落地建议**：Bridge 协议（V1.1-07）采用 HTTPS REST + 分块上传（PUT chunk + offset + 服务端 SHA-256 校验 + 完成原子提交），终端/长任务用 WebSocket；连接前先获取并保存 Bridge 自签证书/指纹，所有 HTTPS/WebSocket 请求带 `caPath` 或证书固定。
- **内存观察**：50MB 流式下载期间 PSS 峰值 94,491 KB（基线约 54MB，GC 后回落），未见 OOM；V1.1-16 的 100MB/批量验收需继续观察网络栈缓冲与回调 `ArrayBuffer` 的 GC 压力。
- **未覆盖（留给后续任务）**：HTTPS 上传、`wss://` 自签证书、真实 Bridge 端点（V1.1-08/09/10）、断网/切换网络、Range 续传（V1.1-10/V1.1-16）。
- **下一步**：V1.1-06 Bridge 技术选型 PoC（Go vs Node/TS）与最小服务骨架。

---

## V1.1-06 Bridge 技术选型 PoC（Go vs Node/TS）与最小服务骨架

- **状态**：通过（2026-12-20）。**选定 Node.js + TypeScript（零第三方运行时依赖）**，决策记为 ROADMAP §0 的 **D8**。
- **环境**：Windows 11 x64；DevEco 自带 Node v24.14.1（`D:\\DevEco Studio\\tools\\node\\node.exe`）与系统 Node v26.13.1；Go 未安装（`go` 不在 PATH，安装工具链需 winget 与用户批准，本轮不引入额外系统依赖）。

### 1. 选型对比（PoC 结论）

| 维度 | Go | Node.js / TypeScript |
|---|---|---|
| 本机工具链 | 未安装；需新增 Go 工具链（系统软件安装需用户批准） | 已具备：DevEco 自带 v24.14.1、系统 v26.13.1 |
| 构建/运行 | `go build` 产单二进制（未实测） | Node ≥ 24 原生类型擦除直接运行 `.ts`，无需构建，package.json `type: module`，零第三方依赖 |
| 代码与启动开销 | 未评估 | 3 个源文件 + 1 个测试文件；起服 `startupMs=286`，`rssKb=67004`（≈65MB），`heapUsedKb=12094` |
| 后续 SSH/SFTP（V1.2） | `x/crypto/ssh`、`pkg/sftp` 成熟 | 需引入 npm 依赖（如 `ssh2`），届时锁定版本、核查许可证与供应链 |
| 结论 | 暂不采用（额外工具链非必要） | **采用**：与现有客户端/Toolchain 一致、离线可跑、骨架与协议开发无额外门槛 |

说明：D8 只选定 Bridge 的实现语言；V1.2 引入 SSH/SFTP 依赖时仍会单独评审并记录。

### 2. 产出（`bridge/`）

| 文件 | 内容 |
|---|---|
| `bridge/package.json` | name `opencode-harmony-bridge`、version `0.1.0`、private、`type: module`、`engines.node >= 24`、scripts `start`/`test`；无 dependencies |
| `bridge/src/config.ts` | `BridgeConfig`；版本 `0.1.0`、协议版本 `0.1`；默认监听 `0.0.0.0:4098`（避免与 OpenCode 4096 冲突）；支持 `--host`、`--port`、`--help` 与 `BRIDGE_HOST` / `BRIDGE_PORT` 环境变量；端口范围 1–65535 校验 |
| `bridge/src/server.ts` | `createBridgeServer(config)`：`GET /api/v1/info` → `{service:"opencode-harmony-bridge", name, version, protocolVersion, status:"ok", capabilities:["health"], uptimeSeconds, time}`；`GET /health` → `{status:"ok", uptimeSeconds}`；未知路由 404 JSON `{error:{code:"not_found",...}}`；方法不允许 405 JSON；结构化请求日志（method/path/status/durationMs，不记录请求体/凭据） |
| `bridge/src/main.ts` | 入口：参数解析、监听后输出 `listening` JSON 日志（含 `startupMs`、`rssKb`、`heapUsedKb`）、SIGINT/SIGTERM 优雅退出 |
| `bridge/test/info.test.ts` | `node:test` 5 条用例：info 字段、/health、404、405、parseConfig 默认/环境变量/参数/非法值 |
| `bridge/README.md` | Windows 11 启动方式（`& "D:\\DevEco Studio\\tools\\node\\node.exe" bridge\\src\\main.ts`）、端点与测试命令 |

App 代码无改动；host 单测仍为 127/127。

### 3. 验证结果（2026-12-20，Windows 11）

- 骨架单测：`node --test bridge/test/info.test.ts` —— Node v24.14.1 `tests 5 / pass 5 / fail 0`（426 ms）；Node v26.13.1 `pass 5 / fail 0`。
- 启动：`node bridge/src/main.ts --host 127.0.0.1 --port 4098` → 日志 `{"event":"listening","host":"127.0.0.1","port":4098,"version":"0.1.0","protocolVersion":"0.1","startupMs":286,"rssKb":67004,"heapUsedKb":12094}`。
- `curl http://127.0.0.1:4098/api/v1/info` → `HTTP/1.1 200 OK`（JSON，`Content-Length: 204`，服务端 `durationMs=2`）：`{"service":"opencode-harmony-bridge","name":"OpenCode Harmony Bridge","version":"0.1.0","protocolVersion":"0.1","status":"ok","capabilities":["health"],"uptimeSeconds":9,"time":"..."}`。
- `curl http://127.0.0.1:4098/health` → `{"status":"ok","uptimeSeconds":9}`；`GET /nope` → 404；`POST /api/v1/info` → 405。
- 验证后已停止测试进程。

### 4. 后续

- V1.1-07：Bridge 协议 v0.1 文档（配对/鉴权、文件 API、分片续传、错误码、版本化），与 `bridge/src/server.ts` 的 `/api/v1/info` 约定对齐。
- V1.1-08：在 `bridge/` 上实现配对与安全（二维码/6 位配对码、token 签发/过期、TLS、日志脱敏）；依赖引入遵循 D8 结论（零依赖优先）。

---

## V1.1-08 Bridge 配对与安全：二维码/6 位配对码、token 签发/过期、TLS、日志脱敏

- **状态**：通过（2026-12-20，Windows 11 + HTTPS 实测）
- **实现位置**：`bridge/`（Node.js + TypeScript，零第三方运行时依赖；D8）

### 1. 参考来源与许可证

| 来源 | 链接/位置 | 说明 |
|---|---|---|
| 协议文档 `docs/BRIDGE_PROTOCOL.md` §2/§5/§8/§9 | 本仓库 | 配对/令牌/错误码/日志脱敏约定（V1.1-07） |
| PRD §5.1/§5.6、决策 D4/D7 | `docs/PRD_V1.1.md`、`docs/ROADMAP.md` | 扫码 + 6 位码手动输入、证书指纹核对、安全默认开启 |
| qrcode-generator 1.4.4（MIT，Copyright (c) 2009 Kazuhiko Arase） | https://github.com/kazuhikoarase/qrcode-generator | 仅用于终端二维码渲染；文件 `bridge/vendor/qrcode-generator.cjs`，许可证 `bridge/vendor/qrcode-generator.LICENSE.txt` |
| OpenSSL 3.5.9（Git for Windows 自带） | 本机 | `bridge/src/tls.ts` 调用 `openssl req -x509` 生成自签名证书 |
| Node.js v24.14.1 内置模块 | `node:crypto`、`node:https`、`node:child_process`、`node:test` | 令牌/哈希/证书指纹（`X509Certificate.fingerprint256`）、HTTPS 服务、测试 |

### 2. 新增/修改代码

| 文件 | 内容 |
|---|---|
| `bridge/src/tls.ts` | `ensureTlsMaterial`：`--cert/--key` 或 `<dataDir>/certs/bridge-cert.pem|bridge-key.pem` 自动生成；openssl 参数 RSA 2048、CN=OpenCodeHarmonyBridge、SAN = 127.0.0.1 + 当前局域网 IPv4 + DNS:localhost + 主机名、CA:TRUE、keyUsage、365 天；私钥 chmod 0600；`fingerprintOfCertPem` = DER SHA-256 小写十六进制（64 字符）；`formatFingerprintGroups` 冒号分组；`collectLanIpv4Addresses` |
| `bridge/src/pairing.ts` | `PairingService`：6 位随机配对码（300s TTL、一次性、最多 5 次错误尝试、新 start 作废旧码/已用码）；二维码载荷 `ochb://pair?v=1&host&port&code&fp`；verify 成功签发 32 字节随机令牌（base64url 43 字符），只保存 SHA-256 哈希；设备记录（deviceId/name/tokenHash/createdAt/lastSeenAt）持久化到 `<dataDir>/state.json`（临时文件 + rename、mode 0600）；最多 16 台设备；`authenticate(token)` 常量时间哈希比较；错误码 `pairing_not_active`/`pairing_code_expired`/`pairing_code_used`/`pairing_code_invalid`/`pairing_too_many_attempts`/`device_limit_reached`/`invalid_argument` |
| `bridge/src/qr.ts` | 基于 vendored qrcode-generator 渲染终端二维码（2 模块静区、ECC M、`██` 块） |
| `bridge/src/server.ts` | `createBridgeServer`（HTTP，测试用）+ `createBridgeHttpsServer`；路由 `GET /health`、`GET /api/v1/info`（capabilities `["health","pairing"]`）、`GET /api/v1/pairing/cert`（公开 PEM + 指纹；无 TLS 时 503）、`POST /api/v1/pairing/start`（仅回环来源，否则 403 `forbidden_admin`；控制台打印二维码/配对码/过期时间/指纹；结构化日志只记 `pairing_started` + `expiresAt`）、`POST /api/v1/pairing/verify`（错误信封映射；成功只记 `deviceId`）；其余 `/api/v1/*` 必须 `Authorization: Bearer`（缺失 401 `missing_token`、无效 401 `invalid_token`、通过后暂 404 等待 V1.1-09/10 路由）；请求日志只记 time/level/event/method/path/status/durationMs |
| `bridge/src/config.ts` | 新增 `--data-dir`、`--cert`、`--key`、`--regenerate-cert` 与 `BRIDGE_DATA_DIR`/`BRIDGE_CERT`/`BRIDGE_KEY`；`--cert`/`--key` 必须成对 |
| `bridge/src/main.ts` | 默认 HTTPS 启动；装配 TLS 材料与 PairingService；启动日志增加 `tls`/`certFingerprint`/`certGenerated`/`certPath`/`dataDir`；打印分组指纹；SIGINT/SIGTERM 优雅退出 |
| `bridge/test/pairing.test.ts`、`bridge/test/info.test.ts` | 新增 11 条配对/安全/TLS/日志脱敏测试；更新 capabilities 断言与非 API 未知路径 404；合计 15 条 |
| `bridge/package.json`、`bridge/README.md`、`.gitignore`、`docs/BRIDGE_PROTOCOL.md`、`AGENTS.md` | test 脚本纳入两份测试；README 更新 HTTPS/配对/openssl/权限说明；`.gitignore` 增加 `/bridge/data/`；协议补充 `GET /api/v1/pairing/cert`；AGENTS 更新 bridge 条目 |

### 3. 实测数据（2026-12-20，Windows 11，Node v24.14.1）

- 单测：`node --test bridge/test/info.test.ts bridge/test/pairing.test.ts` → **tests 15 / pass 15 / fail 0**。
- TLS 启动（默认 data dir `bridge/data`）：日志 `{"event":"listening","host":"127.0.0.1","port":4098,"version":"0.1.0","protocolVersion":"0.1","tls":true,"certFingerprint":"3f72dbb9c0b67147f3053157334e1dc34beb4afd738e3fafaa896582e9eedf32","certGenerated":true,"certPath":"...\\bridge\\data\\certs\\bridge-cert.pem","startupMs":456,"rssKb":70664,"heapUsedKb":12134}`；生成 `bridge-cert.pem`（1244 字节）与 `bridge-key.pem`（1732 字节），指纹与启动日志一致。
- TLS 校验：不带 `--cacert` 的 `curl https://127.0.0.1:4098/api/v1/info` 失败（curl exit 60，自签证书被默认信任库拒绝）；带 `--cacert bridge/data/certs/bridge-cert.pem` → 200 JSON `capabilities:["health","pairing"]`；`GET /health` → 200。
- 证书引导：`GET /api/v1/pairing/cert` → `hasPem=true`、`fingerprint` 64 位且与启动日志证书指纹一致。
- 发起配对：`POST /api/v1/pairing/start`（回环；body `{"advertiseHost":"127.0.0.1","port":4098}`）→ 200：`code` 6 位数字、`ttlSeconds=300`、`host=127.0.0.1`、`port=4098`、`qrPayload=ochb://pair?v=1&host=127.0.0.1&port=4098&code=...&fp=...`；控制台输出二维码块（45 行 `██` 图形）、“Pairing code: …”、“Expires at: …”、“Fingerprint: 3F:72:…:32”。
- 错误配对码：verify 错误 6 位码 → `400 {"error":{"code":"pairing_code_invalid","message":"Pairing code is incorrect","retryable":false,"details":{"attemptsRemaining":4}}}`。
- 正确配对码：verify → 200：`deviceId` 以 `dev_` 开头（长度 20）、`token` 长度 43 且匹配 base64url、`bridgeName=Hasee`、`protocolVersion=0.1`、`certFingerprint` 64 位。
- 一次性：同一配对码再次 verify → `400 {"error":{"code":"pairing_code_used","message":"Pairing code was already used","retryable":false}}`。
- 鉴权门禁（`GET /api/v1/fs/roots`）：无令牌 → `401 missing_token`；`Bearer bad-token` → `401 invalid_token`；有效令牌 → `404 not_found`（鉴权已通过；fs API 属 V1.1-09）。
- 日志脱敏（`bridge/data/server.log`）：令牌出现次数 **0**；JSON 日志行中出现配对码 **0**；`Bearer`/`Authorization` 出现 **0**；事件统计 listening 1、request 10、pairing_started 1、pairing_failed 2、pairing_verified 1、auth_failed 2；结构化日志行不含 token/code/authorization 字段。
- 状态文件：`bridge/data/state.json` 设备数 1、名称 `nova 14 Ultra`、`tokenHash` 等于 `sha256(token)`、文件不含明文 token。
- 备注：配对码/二维码必须展示给 PC 用户（控制台 UI 输出，不是日志）；测试用配对码已消费失效，本文档不记录其具体值；测试后服务已停止。

### 4. 结论与后续

- V1.1-08 通过：HTTPS 自签证书自动生成/加载 + SHA-256 指纹；6 位配对码（TTL 300s、一次性、5 次错误上限、重开作废）与 `ochb://pair` 载荷/终端二维码；令牌签发、只存哈希、持久化；Bearer 鉴权门禁；结构化日志脱敏（无令牌/配对码/Authorization）。
- 注意：自签证书 SAN 含生成时的局域网 IPv4；PC 的局域网 IP 变化后已配对手机可能校验失败，需要 `--regenerate-cert` 重新生成并重新配对（V1.1-11 客户端需提示身份变化）。openssl 是自动生成证书的前置（或使用 `--cert/--key`）。
- 第三方代码：`bridge/vendor/qrcode-generator.cjs`（qrcode-generator 1.4.4，MIT，Kazuhiko Arase）仅用于终端二维码渲染，许可证随仓库保存；无其它运行时依赖。
- 下一步：Sprint 1 全部完成（V1.1-01~08、V1.1-21）；等待用户确认后进入 Sprint 2（首项 V1.1-09 Bridge 文件 API）。

