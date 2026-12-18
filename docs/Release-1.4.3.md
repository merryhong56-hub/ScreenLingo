# ScreenLingo 1.4.3 / build 20 — 功能完善构建版（审查修复）

## build 20 增量修复（相对 build 19 的只读审查报告）

### P1（全部处理）

1. **重试翻译不再删除持久翻译记忆**：`AppDelegate.retryTranslation()` 只清空内存 `translationCache`、近期上下文与失败状态并重启扫描，不再调用会执行 `translationMemory.clear()` 的路径；控制窗按钮帮助文本明确“不会删除翻译记忆”。只有“翻译记忆…”窗口的“清空全部”（带确认）会删除持久记忆。
2. **Keychain 读取缓存与防误删**：`KeychainStore.readResult` 区分 `found / notFound / failed(OSStatus)`；`Settings` 启动后首次访问一次性读取并缓存 API Key，之后 `localAIAPIKey` / `localAIAPIKeyStorageDescription` / `localAIConfig` 不再反复同步 IPC。读取失败时保留旧版明文备用值，空输入保存返回 `preservedAfterReadFailure`，不会删除原 Key；设置窗口显示橙色提示，保存结果区分成功 / 明文兜底 / 保留原 Key。
3. **endpoint 拼接与缓存签名脱敏**：`LocalAIConfig` 用 `URLComponents` 构造 `/v1/chat/completions` 与 `/v1/models`，保留原 query（如 Azure `api-version`）与请求所需 userinfo，支持 `host`、`host/v1`、`host/v1/chat/completions` 与自定义前缀；`cacheSignature` 使用脱敏后的同意身份（去除 user/password/query/fragment）加 query 的 FNV 短摘要，不再把 query token/凭据写入缓存 key 或导出的记忆 JSON。
4. **导入安全与真实计数**：翻译记忆导入限制 20 MB、术语导入限制 5 MB；替换导入翻译记忆前弹出确认（显示文件名与当前条数）；`TranslationMemoryStore.importData` / `CustomGlossaryStore.importData` 返回 `imported / added / updated / skipped / effective`，界面显示实际新增/更新/丢弃数，超出 3000/2000 条上限时明确提示。

### P2 与卫生项（本轮处理）

- 扫描队列：`prefetched` 移到 `guard !busy` 之后；前台窗口从有到无（`frontID == nil`）也清理旧覆盖层；稳定闸门对同一显示器连续 4 轮 pending 后停止强制重扫，避免视频字幕/进度条下 0.1 秒全屏 OCR 不停。
- 状态与签名：部分失败橙色状态附带 `fallbackNote`；`localAIConfig` 与 `localAIContextEnabled` 在每次扫描开始时快照并全程复用；主引擎缓存未命中时会按当前回退链检查回退引擎的缓存 tag，跨启动可读回回退结果；本地 AI 设置保存后清除旧 `cacheSignature` 的持久记忆条目，释放 3000 条配额。
- 翻译记忆：`flushAsync` 改为 0.8 秒 debounce，0.1 秒刷新时不再每次全量编码/写盘；merge 导入覆盖同 key 时刷新到最近顺序；语言码清单统一为 `KnownTargetCodes`（由自测校验与 `AppLanguage.targets` 一致）。
- 本地 AI：`probe` 在 `/models` 返回 404/405 或空列表时降级为直接 chat 测试；`reasoning_effort: "none"` 仅对推理模型发送，400 且错误指向该字段时去掉重试一次；批量 400/413/422 也纳入逐条回退；`looksLikeProperName` 只放行常见全大写缩写（API/URL/PDF 等），CANCEL/SAVE/NEXT/DONE、含空格的 “Version 2” 正常翻译；设置窗口校验模型非空，获取模型列表不覆盖当前输入，测试连接/获取列表不持久化远程同意（仅“保存”时持久化）。
- 术语库：`"*"` 与 `""` 统一归一化为 `""`；更新条目保留启用/停用状态；导入/加载去重并校验 `GlossaryFile.version == 1`；短于 4 字符的术语只做整行精确匹配，长术语子串匹配使用 ASCII 词边界；规范化折叠全半角与大小写；`save()` 失败在窗口显示警告，损坏文件改名为 `glossary.corrupt-*.json` 后再允许新保存。
- 诊断与其他：`DiagnosticRedactor` 补 JSON 引号键（`"api_key": "..."`）与 URL userinfo（`https://user:pass@host`）脱敏及断言；诊断报告/弹窗措辞改为“不含截图和 API Key；日志尾部可能含极少量模型返回片段”；`Translator` 写缓存统一传入 `context/glossary`，在线槽位取消时归还 `nextOnlineSlotAt`；语言包菜单项始终可用（与控制窗按钮一致）；`DebugLog` 目录检查只做一次；翻译记忆/术语库/本地 AI 设置窗口 `show()` 只在首次居中。
- 发布打包：应用 ZIP、源码 ZIP、全部资料 ZIP 统一使用 `COPYFILE_DISABLE=1` 与 `zip -X` 并排除 `__MACOSX/`、`.DS_Store`。

### build 20 验证记录

| 检查 | 结果 |
|---|---|
| `Tools/RunSelfTests.sh`（四组） | 全部 PASS：scan-state；持久缓存 2205 条；pipeline（新增全角折叠、短术语 hints、`"*"`/`""` 去重、版本拒绝、导入计数、记忆 merge 顺序、JSON/URL 脱敏）；新增 `SettingsSelfTest`（带 query/userinfo endpoint、cacheSignature 脱敏、consent identity、基础/完整路径、reasoning_effort 判定、CANCEL/SAVE 等专名判断、语言码一致） |
| `./build.sh` | PASS，0 error / 0 warning，arm64-apple-macos26.0 |
| `codesign --verify --deep --strict` | PASS（ad-hoc） |
| Info.plist / 产物 | `1.4.3` / build `20`；二进制 SHA256 见根目录 `ScreenLingo-1.4.3-SHA256.txt` |
| build 20 界面/真实屏幕回归 | 本轮未重新执行界面自动化与真实截屏回归；build 19 的界面检查历史见下方，build 20 的修复依赖静态/自测与编译校验，覆盖 `/Applications` 后仍需按下方 12 步清单实机回归 |
| 发布归档 | 不含 `__MACOSX/` 与 `.DS_Store`，`02-发布/SHA256.txt` 校验通过 |

### 尚未纳入（仍属后续建议）

任意区域框选捕获、翻译记忆搜索/按引擎语言筛选/单条删除/导入前预览/CSV 导出、术语库 CSV/TSV 批量导入与“保留原文不翻译”类型、全局快捷键、权限自检与一键重置面板、诊断报告中的最近回退历史列表、窗口标题级排除、完整动态字体与全面 VoiceOver 顺序审计。

---

## 定位

1.4.3 以 1.4.2 修复稿为基线，落实 `Release-1.4.2.md` 中“暂未纳入的较大功能”清单的主要项目：最新帧优先 single-flight 队列、用户自定义术语库、翻译记忆管理 UI、可选引擎回退链、仅当前活动窗口捕获范围、本地 AI 模型列表/预设/回环提示、脱敏诊断导出、控制窗滚动与基础 VoiceOver 标签。

本版本已在当前 Mac（macOS 27.2.1 / 26B131 / arm64）完整编译为 `1.4.3`（build `20`），四组自测全部通过。**已覆盖安装到 `/Applications/ScreenLingo.app` 并启动控制窗验证，GitHub `main` 与 `v1.4.3` Release 已更新**；ad-hoc 重签名后 macOS 会使旧屏幕录制授权失效，因此真实截屏→翻译链路需重新授权后按下列清单回归。

## 本轮新增与修复

### 1. 最新帧优先 single-flight 队列（`AppDelegate.swift`、`PipelinePolicy.swift`）

- 扫描忙碌时定时触发不再直接丢弃，而是置 `queuedScan` 并调用低频探针。
- 探针间隔为 `max(0.2, min(0.5, 刷新间隔 × 1.5))` 秒；截取最新画面后与在途帧（显示 ID 集合、hash、缩略图）比较。
- `ScanQueuePolicy.shouldPreempt`：相同 hash 不抢占；保护区域变化抢占；缩略图像素差 ≥ 6% 才抢占；无误帧时不抢占。
- 抢占路径递增 generation、取消旧任务、清空覆盖层/屏幕状态/稳定闸门/近期上下文，并用预取的 `DisplayShot` 立即开始新扫描。
- `scanAttemptID` 标识每次扫描任务；探针与任务 `defer` 都校验 attempt，避免旧探针或旧任务误抢占/误清理刚开始的新扫描。
- 翻译期间合并的触发在任务结束后立即补扫。

### 2. 用户自定义术语库（`CustomGlossary.swift`、`GlossaryWindow.swift`）

- 术语按整行匹配：去首尾空白、合并连续空白、去末尾 `… . : ：`、转小写后比较。
- 可按目标语言保存，也可选“所有目标语言”通配；**指定语言的术语优先于通配术语**。
- 命中后直接覆盖内置 `UITermGlossary` 与模型输出，不读写翻译缓存；术语修改后重置当前状态，运行中会重启扫描。
- 本地 AI 会把命中的术语（最多 12 条）作为 `Mandatory user glossary` 注入 system prompt；本地 AI 运行期缓存 key 加入术语 FNV 指纹。
- 管理窗口：添加/更新、删除、启停、选择目标语言、导入（合并更新）与导出 JSON。
- 文件：`~/Library/Application Support/ScreenLingo/glossary.json`，目录 `0700`、文件 `0600`、原子写、最多 2000 条。

### 3. 翻译记忆管理 UI（`TranslationMemory.swift`、`TranslationMemoryWindow.swift`）

- 新增 `TranslationMemoryRecord` 与 `recentRecords(limit:)`：按 FIFO 顺序倒序展示最近 300 条，可过滤无法解析的 key；解析兼容 localAI 的长引擎 tag 以及原文包含 `|` 的情况。
- 新增 `exportData()`、`importData(merge:)`：支持合并导入（同 key 覆盖、保留现有其它条目）和替换导入；校验文件版本 1/2。
- 管理窗口：表格显示引擎、语言对、原文、译文；导出 JSON（写为 `0600`）；合并导入；替换导入；带二次确认的清空全部；变更后同步内存 `translationCache`。
- 修复数据安全问题：切换软件范围（黑/白名单、勾选应用）和切换捕获范围不再调用 `clearTranslationCache()` 清空全部持久翻译记忆，只重置当前画面状态。

### 4. 可选引擎回退链（`PipelinePolicy.swift`、`AppDelegate.swift`、`Settings.swift`）

- 新增设置 `fallbackToLocalEnabled`（默认开）、`fallbackToOnlineEnabled`（默认关）及控制窗复选框。
- 主引擎整组失败后先逐条重试；仍缺失的行按 `EngineFallbackPolicy.fallbackChain` 补翻：
  - 主引擎为本地 AI 或在线：可回退 Apple 本地翻译（开关开启时）；
  - 主引擎不是在线：可回退 MyMemory，但**必须**同时满足 `fallbackToOnlineEnabled` 与 `onlineConsentGiven`；
  - 主引擎为 Apple 本地时默认不回退（避免离线引擎失败后静默变成其他引擎）。
- 各引擎结果按各自引擎 key 写入运行时缓存和翻译记忆；状态栏显示“已回退：…”。
- 修复 UI 缺陷：未同意在线翻译时“允许回退到在线 MyMemory”复选框仍可点击，勾选后弹出确认；取消则回滚勾选状态。

### 5. 捕获范围：整屏 / 仅当前活动窗口（`Settings.swift`、`ControlWindow.swift`、`AppDelegate.swift`）

- 新增 `CaptureScope.fullScreen / .frontWindow`，默认整屏；控制窗下拉框与菜单“翻译范围”子菜单同步。
- `windowRegions(for:)` 在仅活动窗口模式下：
  - 以全局 CGWindowList 顺序选取最前面的非本应用普通窗口作为唯一活动窗口；
  - 只在该窗口实际所在的显示器放行其区域，其它显示器、桌面背景和其它窗口全部排除；
  - 本应用自己的控制窗/面板继续作为强制保护区域；若活动窗口属于黑名单应用，则该窗口区域也排除（不翻译）。
- 切换捕获范围只重启扫描，不删除翻译记忆。

### 6. 本地 AI 设置增强（`LocalAIClient.swift`、`LocalAISettingsWindow.swift`）

- 新增 `LocalAIClient.fetchModels(config:)`，读取 OpenAI 兼容 `/models`，排序去重；`probe` 复用。
- 设置窗口新增常用预设：Bionic `127.0.0.1:1235`、LM Studio `127.0.0.1:1234`、Ollama `127.0.0.1:11434`。
- 地址输入实时更新范围提示：本机回环（绿色）/ 远程地址（橙色并标注是否 HTTP 明文）/ 无效地址；窗口标题在“本地 AI 设置”与“远程 AI 设置”间切换。
- 新增“获取模型列表”与下拉选择；失败时显示错误状态（不改动当前已填模型）。
- 窗口扩大到 630×600 以容纳新增控件。

### 7. 脱敏诊断导出（`PipelinePolicy.swift`、`AppDelegate.swift`、`ControlWindow.swift`）

- 控制窗“导出诊断…”与菜单项生成纯文本报告：应用版本、系统/架构、显示器、运行/暂停/队列状态、屏幕录制与辅助功能授权、语言/引擎/间隔/捕获范围/回退/联网同意/软件范围、本地 AI endpoint（通过同意身份脱敏）、模型/参数/Key 存储方式、内存缓存/磁盘记忆/术语计数、最近 200 行日志。
- `DiagnosticRedactor` 脱敏：Bearer token、`sk-…`、api_key/token/password/passwd/secret 键值、Authorization 头和用户主目录。
- 报告不包含截图、OCR 原文和 API Key；默认以 `0600` 权限写入；保存后弹出确认并显示路径。

### 8. 控制窗滚动与基础无障碍（`ControlWindow.swift`、各新窗口）

- 控制窗改为 `NSScrollView + FlippedView`，窗口可缩放，最小 430×480；原 1.4.2 全部控件保留。
- 关键下拉框、复选框、按钮、状态文本、表格、输入框补充 accessibility label / help 文本；状态值同步到 accessibility value。
- 说明：本轮完成的是**基础 VoiceOver 标签与可滚动/缩放布局**；“完整动态字体/全面 VoiceOver 朗读顺序审计”和任意区域框选捕获不在本轮范围内。

## 变更文件

新增：

- `Sources/CustomGlossary.swift`
- `Sources/PipelinePolicy.swift`
- `Sources/GlossaryWindow.swift`
- `Sources/TranslationMemoryWindow.swift`
- `Tools/EngineKindStub.swift`
- `Tools/PipelineSelfTest.swift`
- `Tools/SettingsSelfTest.swift`（build 20 新增）
- `docs/Release-1.4.3.md`

修改：

- `Sources/Settings.swift`
- `Sources/KeychainStore.swift`（build 20：读取结果语义与日志）
- `Sources/LocalAIClient.swift`
- `Sources/LocalAISettingsWindow.swift`
- `Sources/Translator.swift`
- `Sources/TranslationMemory.swift`
- `Sources/ControlWindow.swift`（重写）
- `Sources/AppDelegate.swift`
- `Tools/RunSelfTests.sh`
- `Info.plist`（1.4.3 / 20）
- `README.md`、`README.en.md`、`CHANGELOG.md`、`CHANGELOG.en.md`、`docs/安装说明.md`

未改动但兼容：`Analyzer.swift`、`Capture.swift`、`Overlay.swift`、`FocusProtector.swift`、`Glossary.swift`、`LanguagePackWindow.swift`、`TextStabilityGate.swift`、`ScanStatePolicy.swift`、`DebugLog.swift`（build 20 仅将日志目录检查改为一次性）等。

## 配置与数据兼容

- `Info.plist`：`CFBundleShortVersionString = 1.4.3`，`CFBundleVersion = 20`。
- 新增偏好键：`captureScope`（默认 `fullScreen`）、`fallbackToLocalEnabled`（默认 `true`）、`fallbackToOnlineEnabled`（默认 `false`）；旧偏好文件缺少这些键时自动采用默认值。
- `translation-memory.json` 保持 version 2 格式，3000 条上限、FIFO、`0600` 不变；旧文件可直接加载。
- `glossary.json` 为本版本新增，version 1；文件不存在时等同于空术语库，无需迁移。
- 运行配置 `03-运行配置/com.merryhong.screentranslator.plist` 仅保留原部署默认键，新键由应用默认值提供。

## 本地验证结果

| 检查 | 结果 |
|---|---|
| `Tools/RunSelfTests.sh` 扫描状态策略 | PASS（pending 静止画面复扫、稳定画面跳过、保护区域变化、旧 generation 隔离） |
| 持久缓存自测 | PASS（2205 条 reload 一致、FIFO、`0600`、清空落盘、flush 顺序） |
| 1.4.3 管线策略/术语库/记忆/诊断脱敏自测 | PASS（同意守卫、6% 抢占阈值、通配/指定优先级、禁用回退、`0600`、导入导出、记忆解析含 `|`、脱敏；build 20 增补断言） |
| 本地 AI 配置/签名自测（build 20） | PASS（query/userinfo endpoint、签名脱敏、consent identity、reasoning_effort、专名判断、语言码一致） |
| `./build.sh` 完整编译 | PASS，0 error / 0 warning，`arm64-apple-macos26.0` |
| `codesign --verify --deep --strict` | PASS（ad-hoc 签名） |
| Info.plist 版本 | `1.4.3` / build `20` |
| 控制窗界面检查（build 19 阶段） | PASS（滚动区、翻译范围下拉、回退复选框、术语库/翻译记忆/导出诊断按钮；未同意联网时在线回退复选框可点击，Help 提示正确） |
| 术语库窗口（build 19 阶段） | PASS（打开、添加 `Sign in → 登录测试` 写入表格与 `glossary.json`、删除后恢复空列表） |
| 翻译记忆窗口（build 19 阶段） | PASS（打开并显示 1257 条记忆，最近 300 条；未清空用户数据） |
| 本地 AI 设置窗口（build 19 阶段） | PASS（预设、范围标签、模型下拉/获取按钮均显示；Bionic 未运行时“获取模型列表”正确报无法连接） |
| 诊断导出（build 19 阶段） | PASS（生成 14 KB 报告：版本 1.4.3 (19)、系统/显示器/权限/配置/计数/日志尾；无 API Key/截图；文件权限 `0600`） |
| 测试后恢复 | 已恢复备份的 `translation-memory.json` 与偏好，删除测试术语库和临时诊断文件，无残留进程 |

## 尚未完成的实机回归

当前构建为 ad-hoc 签名，重建后 `CGPreflightScreenCaptureAccess = false`、`Accessibility = false`，未做真实屏幕捕获和覆盖层回归。重新在“系统设置 › 隐私与安全性”授权新构建后，按以下顺序验证：

1. **基础链路**：Safari 打开含多段英文的页面（建议 30 段），0.1 秒刷新，确认 OCR→翻译→原位覆盖、背景覆盖无英文露边、长文本缩略规则正常。
2. **最新帧抢占**：使用较慢的本地 AI 或在线引擎时快速滚动/切页，确认旧任务被取消、旧译文不残留、新画面在一个探针周期后开始翻译；观察日志无重复 capture 并发。
3. **同画面静置**：光标闪烁/时钟跳动时不反复取消正在进行的翻译；翻译结束后只补扫一次。
4. **自定义术语**：添加一条英文术语并启用，确认整行命中覆盖模型输出；停用/删除后恢复；切换目标语言验证语言隔离；修改术语后运行中的扫描自动重启。
5. **术语提示词**：本地 AI 模式添加包含术语的较长句子，确认请求 system prompt 含有 `Mandatory user glossary`，模型倾向采用指定译法。
6. **翻译记忆管理**：导出、合并导入、替换导入、清空；清空后当前画面重新请求翻译；导出文件权限 `0600`；切换软件范围/捕获范围后记忆条数不减少。
7. **回退链**：本地 AI 服务停止但保持启用，确认已开启离线回退时使用 Apple 本地翻译并在状态显示“已回退”；在线回退在未同意时不可静默触发；同意后勾选并失败时才发送 MyMemory。
8. **捕获范围**：双显示器/单显示器多窗口下选择“仅当前活动窗口”，确认只翻译最前面的普通窗口、其它屏幕与桌面不翻译、控制窗自身仍被排除；切换应用/黑名单应用行为正确。
9. **本地 AI 设置**：启动 Bionic/LM Studio，使用预设、实时回环/远程/无效地址提示、“获取模型列表”并选择模型、测试连接。
10. **诊断导出**：开启 `ST_LOG=1` 记录几条包含 endpoint/错误的日志，导出诊断检查脱敏、无 Key、无 OCR 原文。
11. **控制窗**：缩放窗口至最小尺寸检查滚动、VoiceOver 朗读顺序与标签。
12. **1.4.2 保留项目**：稳定闸门静止画面、旧任务隔离与安全中断、安全输入恢复、系统阻挡 UI、在线 429、上下文隐私、远程确认、Keychain、输入框保护、语言包窗口、多显示器唤醒、30 段压力。

## 构建与发布状态

- 已生成：`01-源码/ScreenLingo.app`（1.4.3 / build 20）、`02-发布/` 安装包与源码/全部资料归档、`SHA256.txt`、1.4.2→1.4.3 patch 与修复说明。
- 已完成：`/Applications/ScreenLingo.app` 已由 1.4.1 / build 17 覆盖为 1.4.3 / build 20，`codesign --verify --deep --strict` 通过并启动控制窗验证；旧 1.4.2 展开目录已删除，1.4.0 仅保留根目录 `ScreenLingo-1.4.0.zip`。
- 已发布：GitHub 仓库 `main` 已更新到 1.4.3 / build 20，并创建 tag `v1.4.3` 与 Release；Release 资产见下节。
- 待完成：在“系统设置 › 隐私与安全性 › 屏幕录制”重新授权后，按上面的实机回归清单验证真实截屏→OCR→翻译→覆盖链路。

## GitHub 资产文件名

GitHub Release 下载页使用英文文件名，内容与本地中文文件一一对应：

- `ScreenLingo-1.4.3.dmg`：安装镜像
- `ScreenLingo-1.4.3.zip`：应用压缩包
- `ScreenLingo-1.4.3-Source.zip`：源码快照（对应本地 `ScreenLingo-1.4.3-源码.zip`）
- `ScreenLingo-1.4.3-All-Info.zip`：完整资料（对应本地 `ScreenLingo-1.4.3-全部资料.zip`）
- `ScreenLingo-1.4.3-Release-Notes.md`：版本说明（对应本地 `版本说明-1.4.3.md`）
- `SHA256.txt`：校验值，所列文件名与 GitHub 下载名一致