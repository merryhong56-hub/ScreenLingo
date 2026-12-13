## 1.4.0 — 2026-12-13

### 版本定位

在 1.3.3.2 安装版基础上完成三项目融合。保留 Swift + ScreenCaptureKit + Vision + 原生覆盖层架构，不改成 Electron，不直接复制 Windows 参考项目源码。

### 三种翻译引擎

- 新增 `EngineKind.localAI` 与 `LocalAIClient.swift`，支持任意 OpenAI 兼容 `/v1/chat/completions` 服务。
- 新增 `LocalAISettingsWindow.swift`：地址、模型、API Key、温度、最大 tokens、测试连接、填入 Bionic 默认。
- 默认本地 AI 地址 `http://127.0.0.1:1235/v1`，模型 `qwen2.5-1.5b-instruct`。
- 本地 AI 要求模型返回 JSON 字符串数组；数量不符时逐条重试。
- 可疑行检测：英文原样抄回或译文没有 CJK 字符时单独重试；仍失败则剔除该行，不把英文原文当译文。
- 部分行失败不再丢掉整屏结果；`Translator` 保留已成功译文，上层显示部分失败。

### 稳定性与段落

- 新增 `TextStabilityGate.swift`：两帧稳定闸门，第二帧文本一致且位置 IoU ≥ 0.62 或中心距离在容差内才放行；切换前台应用/窗口时重置。
- `Analyzer.mergeParagraphLines` 保守合并：同源语言、字号差 ≤ 1.5、横向重叠 ≥ 55%、垂直间距 ≤ 0.35 行高、总字数 ≤ 600。
- 控制窗口新增“两帧稳定后再翻译”“合并同一段落的短行”开关。

### 覆盖层与交互

- 覆盖层背景改为“源文字矩形 ∪ 译文矩形”，修复中文较短或行数不一致时右侧/上下露出英文。
- 多行段落硬高度上限从“单行高 × 2.5”提高到至少源段落高度。
- 键盘输入保护改为可选：启动时不再强制请求辅助功能；只有主动打开“键盘输入保护…”时才请求。
- 控制窗口改为 460×748，引擎下拉使用 `EngineKind.allCases`，新增“本地 AI 设置…”。

### 保留 1.3.3.2 修复

- 持久翻译记忆：JSON、最多 3000 条、FIFO、目录 0700、文件 0600、原子写。
- 每轮重新枚举截图窗口，覆盖层不会被二次 OCR。
- 屏幕上下 2 pt 半行不翻译、不缓存。
- 锁屏、系统模态、安全输入分别处理；截屏、OCR、翻译、UI 更新四段都检查取消与 generation。
- `FocusProtector` AX 查询在独立串行队列，不阻塞主线程。
- 语言包窗口生命周期、缓存 key 保留大小写与标点、日志权限与轮转等修复全部保留。

### 验证

- 安装包 `/Applications/ScreenLingo.app` 为 1.4.0 / build 16，`codesign --verify --deep --strict` 通过。
- Apple 本地引擎：Safari 30 段英文长页第 16–18 段原位中文覆盖，行距和粗体保持，已翻译行没有英文重影。
- 本地 AI 连接测试：`连接成功，模型 qwen2.5-1.5b-instruct；测试译文：你好，这是一个连接测试。`
- 本地 AI 自测：3 行英译中 0.37 秒，输出完整；9B 模型同批量 1.62 秒。
- 在线 MyMemory：`Hello world` → `你好世界`。
- 稳定闸门与段落合并已在运行日志中出现 `stability gate`、`groups` 和合并块数。
- 整页本地 AI 连续回归被前台全屏视频打断，未形成 30 段逐段通过报告。

### 限制

- ad-hoc 签名导致覆盖安装后 macOS 可能重新要求屏幕录制/辅助功能授权。
- 1.5B 本地模型质量低于 Apple 本地引擎，适合低配/离线兜底；9B 质量更好但更慢。
- 两个 Windows 参考项目已在 Parallels Windows 11 ARM 中验证界面、引擎和覆盖层；完整 OCR→翻译链路受虚拟机 UIA/输入注入限制，未端到端通过。
- 未直接复制 asitass 源码（AGPL-3.0-or-later），只借鉴架构和交互。

## 1.3.3.2 — 2026-12-13

### 合并内容

- 以 `1.3.3` 为基线，合并 `patch1` 的速度、覆盖率与词库修复。
- 合并只读审计的 P0/P1 修复：锁屏状态、取消语义、AX 串行化、429 冷却、长译文几何、语言包生命周期、日志权限、默认黑名单迁移等。

### 新增融合

- **持久翻译记忆**：新增 `Sources/TranslationMemory.swift`，JSON 落盘、FIFO 裁剪、`0600`、原子写入；启动加载，翻译成功异步落盘，普通设置变更不再清空缓存。
- **截图窗口每轮重枚举**：避免刚创建的覆盖层面板被短暂纳入截图，防止译文被再次 OCR。
- **贴边半行保护**：屏幕上下边缘 2 pt 内的半行不翻译、不缓存，解决滚动到底部时 `Screen ingo keens` 一类伪英文与中英混杂碎片。

### 验证

- Safari 30 段英文长页：顶部第 1–6 段、中段第 13–18 段、底部第 25–30 段均正确原位翻译；顶部半行保持原文，底部无碎片。
- 翻译记忆自检 `PASS entries=2204 reload=2204 permissions=0600 clear=empty`。
- DMG 挂载验证：`1.3.3.2 / build 12`，签名通过。
- 安装包：`09-发布-1.3.3.2/ScreenLingo-1.3.3.2.dmg`、`.zip`。

### 版本

- 1.3.3.2 / build 12。

## 1.3.3 — 2026-12-13

### P0 锁屏与最终 UI 边界

- **锁屏查询不再用 false 覆盖已知 true**：`screenLockedNow()` 改为 `Bool?`；`systemDidWake`、`sessionDidBecomeActive`、`startScanning` 只在查询到明确值时更新状态，查询不可用时保留当前状态。`scanOnce` 每轮入口再查一次锁屏；`hasBlockingSystemUI()` 增加 `loginwindow`、`ScreenSaverEngine` 并记录 owner。锁屏查询、锁屏通知、扫描入口都有日志点。
- **最终 UI 更新加硬 guard**：`DispatchQueue.main.async` 在 apply 前检查工作已取消、generation、暂停、安全输入、系统模态和锁屏；任一条件失败调用 `overlay.clear()`。安全输入/系统模态分支从 `hideAll()` 改为 `clear()`，避免下一次 `showAll()` 把旧译文重新放出来。暂停扫描也改为清空而不是隐藏。

### P1 语言、缓存与恢复

- **非拉丁脚本**：`shouldTranslate()` 先按脚本判断；俄语/阿拉伯语/泰语/带变音的法德西葡越文本不再被 `latin >= 3` 和拉丁占比门槛拦掉。自动检测对非 ASCII 字母跳过“清晰英文”过滤；`autoVisionLanguages` 从 `AppLanguage` 派生，补齐 ar/th/vi。NL 把短俄语误判成哈萨克语时按 Cyril 脚本兜底为 ru；阿拉伯/泰/日/韩也有脚本兜底。
- **服务层缓存**：`TranslationService.resetFailures()` 同时清空 `cache`；重试或语言包 ready 不再命中旧译文。
- **在线取消/部分失败**：`myMemoryOne` 重新抛出 `CancellationError`，`myMemoryTranslate` 改为 throwing task group；取消后不再写 45 秒负缓存或译文缓存。AppDelegate 统计期望文本与实际译文数量，缺失时显示橙色“缺少 N/M 条译文”，不再误报绿色。
- **OCR 取消检查**：`analyzeFull` 在 `handler.perform` 后、observation 循环、颜色采样前、去重前检查 `Task.isCancelled`。Vision `perform` 本身不能中断，文档改成“取消阻止后续颜色采样/翻译/UI”，不再承诺“旧任务不会继续 OCR”。
- **长译文几何**：`allTextRects` 先做近似框去重；Paragraph 与内部单行框按包含关系排除；`maxHeight` 以估算单行高为基准，`hardCap = 单行高 × 2.5`，不再用整段高度当最小高度。识别结果也按包含关系去重，避免整段和内部单行同时各画一层。
- **两字母 UI 词**：`OK/No/On` 在 `latin >= 3` 之前放行，和 `Yes/Off` 一致。
- **语言包 ready**：`onReady` 清失败/缓存后，运行中自动 `restartIfRunning()`，静态页面无需等 changed 才恢复。控制窗 `refresh(false)` 不再无条件覆盖橙色失败原因。
- **自动检测提示**：目标/源语言变化会重置 `autoLanguagePromptShown`；候选从 `AppLanguage` 派生并排除目标语言；“准备缺失语言包…”打开实际缺失的第一个 pair，不再固定 en→target。
- **同源同目标**：`beginScanning()` 显式拦截 `source == target` 并提示，不再静默返回空结果。
- **默认黑名单迁移**：新增 `filterDefaultsVersion`；只有无任何既有设置的真正新安装才应用默认 Xcode/Terminal/1Password 等排除列表，升级用户保持空列表，避免隐性行为变更。
- **应用选择器**：运行中应用不再只列 `.regular`；增加 `/Applications`、`/System/Applications`、`~/Applications` 已安装应用，白名单可提前添加未运行应用。
- **技术标识反向边界**：`foo/bar`、`src/main` 这类全小写单斜杠 token 拦截；`Copy/Paste`、`On/Off` 放行。`MINFI` 改用原始 token 判断全大写，不再被 lowercased 比较误放行。
- **旧任务/保护状态**：显示器移除的异步闭包加 generation guard；`ScreenState` 增加保护签名，输入保护区变化但屏幕 hash 不变时强制重扫。
- **缓存 key**：AppDelegate 持久缓存保留大小写和句末标点，Hello. / Hello! / HELLO 不再共享同一条译文。
- **箭头文案**：`→`/`←`/`↔` 不再单独判为数学公式，README 工作流文案可以正常翻译。

### 版本

- 1.3.3 / build 9。安装包 `ScreenLingo-1.3.3.zip`。

## 1.3.2 — 2026-12-13

### 边界修复（对应 1.3.1 只读审查 P0）

- **锁屏/唤醒状态机**：普通锁屏不再依赖 `sessionDidResign`；改用 `CGSessionCopyCurrentDictionary()` 的 `CGSSessionScreenIsLocked`，并监听 `com.apple.screenIsLocked` / `screenIsUnlocked`。会话暂停与屏幕锁定分成两个状态，`systemDidWake` 先判断是否仍锁屏，锁屏不扫帧；恢复路径统一走 `resumeScanningIfPossible()`，确保重新 `startTimer()`。
- **取消语义**：截屏返回后、OCR 前、翻译前、UI 更新前检查 `Task.isCancelled` 和 generation；OCR 的 `Task.detached` 句柄保存在 `analysisTask`，stop/切屏/锁屏会取消。翻译服务内部也检查取消，在线引擎在任务取消后不再发请求，避免把上一个界面/锁屏文字发出去。
- **长译文几何**：`Analyzer` 现在返回全部 OCR 文字矩形（包括未翻译的 CJK/公式行）；覆盖层用已显示译文、全部源行和输入保护区共同计算上下边界。没有邻居时最多扩展到当前行高的 2.5 倍，不再退化为整屏；输入保护区也参与高度限制。

### P1 修复

- 菜单栏修改刷新间隔会同步 `removalDelay` 并刷新控制窗；菜单改语言/引擎/背景填充也会刷新控制窗。
- 技术标识过滤：句内嵌邮箱/URL/路径整行跳过；`Continue.`、`Done.`、`(Optional)`、`Copy/Paste`、`On/Off` 不再被误判为代码。
- `FocusProtector` 缓存按前台 PID 区分，切应用立即清空缓存。
- 在线负缓存全部命中时抛出“冷却中”错误，不再静默返回空并显示绿色状态；本地 `.supported` 缺包会记入 `failedPairs`，避免每轮重复查语言可用性。
- 翻译缓存 key 加入引擎类型，在线/本地缓存不会互相复用。
- 自动检测启动时检查候选语言包，缺失会弹窗说明；不再只准备英语却静默部分失败。
- 控制窗状态与 running 分离，`refresh()` 不再覆盖橙色错误/暂停提示；白名单零勾选文案改为“不会翻译任何窗口（除非勾选 Finder/应用）”。

### 版本

- 1.3.2 / build 8。安装包 `ScreenLingo-1.3.2.zip`。

## 1.3.1 — 2026-12-13

### 稳定性修复（对应只读审查 P0）

- **重试真正生效**：`TranslationService.resetFailures()` 已接入“重试翻译”和语言包准备成功回调；重试会同时清空 `failedPairs`、`onlineFailureUntil`、本地会话和节流时间，离线/在线失败不再需要退出 App。
- **扫描并发**：`busy` 只在 generation 未变化时复位；stop/切屏/切应用会取消旧 `Task` 并递增 generation，旧任务不会把新任务的 `busy` 清掉。`ScreenScanner` 改为 actor，`cachedContent`/`filters` 的读写串行化。
- **锁屏暂停**：`sessionDidResign` 停止定时器、取消扫描、停止截屏并清空覆盖层；`sessionDidBecomeActive` 清零退避、重建定时器并立即扫描。`scanOnce` 也增加 `sessionInactive` 守卫。
- **公式过滤**：`containsMathSymbols` 提前到 CJK 分支之前，自动检测/中文源下的 `面积=长×宽`、`∠ABC`、`∑` 不再被送翻译并覆盖。
- **长译文溢出**：按相邻块上下边界计算可用高度，字号最低缩到 55%；仍放不下用省略号截断，底板同步收在可用区域内，不再盖住邻行原文。
- **淡出保留**：`ingest` 把 `removing` 块 append 到下一轮，0.1–0.5 秒档不再截断淡出。

### P1 修复

- 运行中修改刷新间隔时同步更新 `overlay.removalDelay`。
- “准备翻译语言包”不再静默把引擎改成 local；准备成功后回调清除失败记录和翻译缓存；自动检测会提示只先准备英语包，其他语言需在系统设置下载。
- 路径/代码标识符过滤：绝对路径、`~/`、Windows 路径、`::`/`->`、带下划线/点号/括号的单 token、PascalCase 标识符不再翻译。
- 新增默认排除应用：Xcode、Terminal、iTerm、Warp、VS Code、Sublime Text、Android Studio、JetBrains IDE、Photoshop、1Password、Bitwarden、钥匙串访问。
- 延迟创建 `PixelBuffer` 到第一次文字颜色采样之前；没有可翻译行时不再复制整屏 RGBA。
- AX 超时从 0.2 秒降到 0.08 秒，焦点保护结果缓存 0.5 秒。
- 技术说明/README 与实现对齐；README 移除内嵌英文全文，改为中文/英文两份互链；补回隐私章节；zip 改用 `ditto --sequesterRsrc`，不再带 `__MACOSX`。

### 版本

- 1.3.1 / build 7。安装包 `ScreenLingo-1.3.1.zip`。

# Changelog

## 1.3.0 — 2026-12-13

### 翻译与覆盖

- 修复 5 行以上长文本只翻一部分：不再按“行数”丢弃高文本框，高框上限放宽到 900pt；Vision 把多行作为单个段落返回时，按可见行高估算字号并完整绘制。
- 修复长段落里只有第一行有译文：英文过滤不再因为 ProRes、HEIF、C15、FX/DX 等技术词或型号整行拒译，改为按功能词/词典词/可发音词打分；英文源下低置信度伪英文碎片仍会被过滤。
- 修复输入框仍可能被翻译：焦点输入框保护区域向外扩 8pt，OCR 过滤从“只看中心点”改为“矩形相交”，减少只压住输入框边缘/半行的情况；自身控制窗继续作为 OCR 硬保护区。
- 自动检测模式不再直接丢弃含中日韩文字的行；按脚本判断后交给语种检测，中文/日文源也能进入翻译。
- 在线翻译失败保留负缓存（45 秒）和请求节流（0.65 秒），避免 0.1 秒档反复请求同一批失败文本。
- 翻译失败改为按语言组/逐条降级：失败块隐藏，其余继续显示；控制窗口新增“重试翻译”，菜单栏也保留重试入口。
- 覆盖层不再每轮重排窗口层级，只在窗口创建/尺寸变化时 `orderFrontRegardless`；保护区无变化时不重绘整屏。
- 淡出改为按时间判断，不再出现“3 秒档要等 6 秒旧译文才消失”的问题。

### 性能与稳定性

- 静止画面不再为每块屏构造整屏 RGBA 像素缓冲；只有实际需要 OCR 的帧才创建，双屏 0.1 秒档可明显降低内存带宽和 CPU。
- 多显示器对重复 displayID 去重；镜像/扩展屏下不会因 `Dictionary(uniqueKeysWithValues:)` 重复键崩溃。
- 新增睡眠唤醒、锁屏/恢复、屏幕参数变化后的重新初始化和覆盖层恢复。
- 权限等待从最长 20 秒静默轮询缩短为约 5 秒，并在控制窗口显示等待/失败状态。

### 控制与软件范围

- 控制窗口新增 **刷新间隔** 选择（0.1–3.0 秒），不再只能从菜单栏改。
- 黑白名单继续使用独立存储，切换模式不会把原来的勾选项直接反义；列表支持一键反转。
- Finder（桌面）单独列出，可控制桌面背景/图标文字是否翻译。
- 控制窗口标题、应用显示名改为 **ScreenLingo · 屏幕翻译**，版本升为 1.3.0 / build 6。

### 文档

- README 重写为中英双语，补充刷新间隔的真实含义、权限排查、输入保护和长文本的已知限制。
- 新增 `README.en.md` 英文版；新增 `docs/Release-1.3.0.md` 双语发布说明。
- 更新安装说明/技术说明中与 1.3 不一致的表述。


## 1.2 — 2026-12-12

- 刷新间隔下限从 0.4 秒改为 0.1 秒，菜单新增 0.1/0.2 秒档位。
- 修正滚动/平移时的译文拖影：大幅场景变化时快速归位，未匹配的旧译文立即淡出。
- 修正切换应用/窗口后上一界面译文残留：前台应用或窗口变化（包括切回本应用控制窗口）时立即清空覆盖层，再重新识别。
- 新增键盘输入保护：读取焦点输入框/文本区，输入框内的英文不翻译、不覆盖；每轮扫描同步保护区，旧译文立即撤掉。
- 新增辅助功能权限入口与首次启动提示；控制窗口显示键盘输入保护状态。
- 新增软件范围黑名单/白名单切换：可选择“不翻译勾选的软件”或“只翻译勾选的软件”，列表支持一键反转勾选；Finder（桌面）单独列出，可控制桌面背景是否翻译。
- 增强“只翻译明显英文”：加入系统英文词典、大小写/缩写和单字碎片校验，拒绝中文界面被 OCR 误识别出的伪英文碎片（如 `MINFI ES`、`Regi`），避免中文界面被乱盖译文。
- 修复多显示器切换、窗口拖动等情况下旧译文短暂残留的问题；优化快速扫描时的结果作废与清屏逻辑。

## 1.1 — 2026-12-12

- 译文块支持平滑跟随：位置、尺寸、字号和颜色在 0.45 秒内插值过渡。
- 增加翻译缓存；同一段文字不重复翻译，减少跳动。
- 连续两次识别不到译文块才淡出，降低 OCR 抖动导致的闪烁。
- 只翻译特征明显的英文：跳过中文、数学公式/符号、邮箱和网址。
- 新增“选择不翻译的软件…”：按应用排除窗口，设置会持久保存。
- 新增独立控制窗口；应用改为 Dock 可切换的普通应用，解决 macOS 26 菜单栏图标被刘海遮挡的问题。
- 刷新间隔默认 0.6 秒，可在 0.4–3.0 秒之间调整。
- 优化权限检查与首次授权流程。

## 1.0 — 2026-12-12

- 首个可用版本：ScreenCaptureKit 截屏、Vision OCR、Apple Translation 本地翻译、透明覆盖层原位显示。
- 支持多显示器、菜单栏/控制窗口、语言选择、离线/在线引擎。
