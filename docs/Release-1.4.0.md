# ScreenLingo 1.4.0 / build 16 版本说明

## 版本定位

1.4.0 是在 1.3.3.2 安装版基础上完成的三项目融合版本。保留 Swift 原生架构，不改成 Electron，不照搬 Windows 项目代码。

三个来源：

1. ScreenLingo 1.3.3.2：Swift + ScreenCaptureKit + Apple Vision + 原位覆盖层。
2. OKTW-Network/Translator-Overlay：借鉴文字稳定性、上下文一致性和覆盖层跟随思路。
3. asitass/Translation-Overlay：借鉴段落合并、持久化缓存和多引擎可替换思路。

## 新增内容

### 1. 三种翻译引擎，用户自行选择

- 本地翻译（Apple，离线）：默认引擎，使用系统 Translation 框架，速度最快，不需要外部服务。
- 本地 AI（OpenAI 兼容）：可连接 Bionic / LM Studio、Ollama、LocalAI 等本地服务。
- 在线翻译（MyMemory）：无本地模型时的兜底，需要用户显式同意联网。

引擎下拉框直接切换。本地 AI 有独立设置窗口，可填写服务地址、模型名、API Key、温度和最大输出 tokens，并提供“测试连接”。

### 2. Bionic 本地 AI 接入

- 默认地址：`http://127.0.0.1:1235/v1`（Bionic 实际端口，不是 LM Studio 常见的 1234）。
- 已下载轻量模型：`qwen2.5-1.5b-instruct`，Q4_K_M，约 1.0 GB。
- 模型路径：`~/.lmstudio/models/lmstudio-community/Qwen2.5-1.5B-Instruct-GGUF/qwen2.5-1.5b-instruct-q4_k_m.gguf`。
- Bionic 内已用 `lms load` 加载，API model id 为 `qwen2.5-1.5b-instruct`。
- 另有 `qwen/qwen3.5-9b` 可用，质量更好但更慢；它是推理模型，必须发送 `reasoning_effort: "none"` 才能用于实时翻译。

请求使用 `/v1/chat/completions`，要求模型返回 JSON 字符串数组。模型偶尔把某一行英文原样抄回时，客户端会对可疑行单独重试；仍然失败就丢弃该行，不把英文原文当作译文画上去。

### 3. 两帧稳定闸门

新增 `TextStabilityGate.swift`：

- 第一帧只记录候选文本和位置，不翻译；
- 第二帧文本一致、位置 IoU ≥ 0.62 或中心距离在容差内，才放行；
- 连续变化的动画文字、滚动中的半行不会立即触发翻译；
- 切换前台应用或前台窗口时，稳定闸门与补扫计数一起重置，避免旧界面候选污染新界面。

界面开关：`两帧稳定后再翻译（减少滚动闪烁）`，默认开启。

### 4. 段落合并

`Analyzer.mergeParagraphLines` 采用保守合并：

- 同源语言；
- 字号差 ≤ 1.5；
- 横向重叠 ≥ 55%；
- 垂直间距 ≤ 0.35 行高；
- 合并后总字数 ≤ 600。

只合并同一段落的短行，列表、表格、不同字号仍然保留行级边界。界面开关：`合并同一段落的短行（更连贯）`，默认开启。

### 5. 覆盖层背景修复

1.3.3.2 的覆盖层只按译文高度画背景，中文比英文短或行数不一致时，源英文会从右侧、上下边缘露出来。1.4.0 改为覆盖“源文字矩形 ∪ 译文矩形”，并把多行段落的硬高度上限从“单行高 × 2.5”提高到“至少等于源段落高度”。

### 6. 键盘输入保护改为可选

键盘输入保护需要“辅助功能”权限，但它是增强功能，不应阻塞屏幕翻译。1.4.0 启动时不再强制弹辅助功能授权；只有用户主动点菜单或窗口里的“键盘输入保护…”时才请求。未授权时状态显示“可选：需辅助功能权限”，翻译照常运行。

### 7. 保留 1.3.3.2 的修复

- 持久翻译记忆：JSON、最多 3000 条、FIFO 裁剪、目录 0700、文件 0600、原子写。
- 每轮重新枚举截图窗口，覆盖层不会被二次 OCR。
- 屏幕上下 2 pt 内的半行不翻译、不缓存。
- 锁屏、系统模态、安全输入分别处理。
- 截屏、OCR、翻译、UI 更新四段都检查取消与 generation。
- `FocusProtector` 的 AX 查询在独立串行队列，不阻塞主线程。
- 语言包窗口生命周期、缓存 key 大小写与标点、日志权限与轮转等 1.3.3.2 修复全部保留。

## 实测记录

环境：macOS 26，Apple Silicon，Safari，30 段英文长页 `/tmp/ScreenLingo-Test.html`。

- 安装：`/Applications/ScreenLingo.app` 为 1.4.0 / build 16，`codesign` 校验通过。
- Apple 本地引擎：Safari 长页中第 16–18 段出现原位中文覆盖，行距和粗体保持，已翻译行没有英文重影；截图 `/tmp/apple16.jpg`。
- 本地 AI 连接：应用内“测试连接”返回 `连接成功，模型 qwen2.5-1.5b-instruct；测试译文：你好，这是一个连接测试。`。
- 本地 AI 自测：3 行英译中 0.37 秒，输出完整；9B 模型同批量 1.62 秒。
- 屏幕捕获：`preflight=true`，主屏 1728×1117，另有 iPad 副屏 1016×810。
- 稳定闸门和段落合并已在运行日志中出现 `stability gate`、`groups` 与合并后的块数；长页连续滚动仍受用户切回全屏视频打断，未完成 30 段逐段计数。

## 已知限制

- ad-hoc 签名导致每次覆盖安装后 macOS 可能重新要求屏幕录制/辅助功能授权；这是 TCC 的正常校验。
- 1.5B 本地模型质量明显低于 Apple 本地引擎，适合低配/离线兜底；追求质量可切换到 9B，但延迟更高。
- 本地 AI 整页长页自动回归被前台全屏视频打断，尚未形成 30 段完整通过报告。
- 两个 Windows 项目已在 Parallels Windows 11 ARM 中部署并验证界面、引擎和覆盖层；完整 OCR→翻译链路受虚拟机 UIA/输入注入限制，未端到端通过。
- 未直接复制 asitass 源码，其许可证为 AGPL-3.0-or-later；只借鉴架构和交互。

## 安装与模型

安装包见本目录。首次打开如提示“未受信任的开发者”，右键应用选择“打开”。

本地 AI 使用步骤：

1. 打开 Bionic，确认本地服务运行在 1235 端口。
2. 在 ScreenLingo 选择“本地 AI（OpenAI 兼容）”，点“本地 AI 设置…”。
3. 服务地址填 `http://127.0.0.1:1235/v1`，模型填 `qwen2.5-1.5b-instruct`。
4. 点“测试连接”，成功后保存。
5. 回到主窗口点“开始屏幕翻译”。

模型文件不放进 DMG，避免安装包超过 1 GB；本机已下载并加载。换机时可从 `https://hf-mirror.com/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf` 下载后用 Bionic 加载。

## 发布文件

- `ScreenLingo-1.4.0.dmg`：推荐安装包。
- `ScreenLingo-1.4.0.zip`：应用压缩包。
- `ScreenLingo-1.4.0-源码.zip`：当前 Git 标签 `v1.4.0` 的源码快照。
- `ScreenLingo-1.4.0-全部资料.zip`：源码、安装包、版本说明、Windows 报告、运行配置备份和根 README 的完整归档。
- `Windows参考项目-部署与测试报告.md`：Parallels Windows 11 ARM 虚拟机部署与验证记录。
- `SHA256.txt`：DMG、ZIP、源码包和全部资料包的 SHA256。
