# ScreenLingo 1.4.1 / build 17 版本说明

1.4.1 是基于 1.4.0 / build 16 的独立修复副本，原始 1.4.0 保留。它保留 Swift + ScreenCaptureKit + Vision + 原生覆盖层架构，不改成 Electron，也不直接复制 Windows 参考项目源码。

## 本次修复重点

### 1. 扫描状态机

- 稳定闸门第二帧仍 pending 时，不再把真实画面 hash 写回；未稳定行会在后续扫描补翻，不会永久空白。
- 最终 UI guard 失败时，同时清空覆盖层、`screenStates`、稳定候选和近期上下文。瞬时安全输入、系统弹窗或锁屏恢复后，即使画面不变也会重新 OCR。
- 切换应用、窗口、显示器、源语言、目标语言或引擎时复位稳定状态；显示器热插拔同时清理前台窗口与旧候选。

### 2. 本地 AI 可靠性

- 批量请求和单条请求分离，单条最多重试一次，不再递归调用自身；异常多行输出只发出有限请求后返回。
- 分批、单条重试和 HTTP 请求前都检查取消；切应用、停止或锁屏后旧批次不再继续发送 OCR 文字。
- `max_tokens` 尊重用户设置，不再把上限当成最低值。
- 用显式字典写入替代 `Dictionary(uniqueKeysWithValues:)`，重复文本不会崩溃。
- 可疑行只拦“仅标点/大小写变化”和明显英文解释句；GitHub、iPhone 15、API 等产品名/缩写允许原样保留。

### 3. 上下文与隐私

- 近期上下文按 `bundleID + windowID + source + target + engine` 隔离；切换应用、窗口、语言、引擎、停止扫描和清空缓存时清理。
- 设置窗口新增“发送近期屏幕文字作为术语上下文”开关，说明最多 6 行原文和译文会发送到 endpoint；默认开启，可关闭。
- 开启上下文的译文不写入跨启动持久缓存，避免不同应用/窗口串用同一译文。
- API Key 保存在 macOS Keychain，并迁移 1.4.0 的 UserDefaults 明文 Key；只有 Keychain 失败才回退到本机偏好设置。
- 非 loopback endpoint 在保存和启用引擎时弹窗确认，说明 OCR 文字、近期上下文和 API Key 会离开本机；HTTP 地址提示明文风险。
- 本地 AI 缓存签名加入 endpoint、模型、温度、maxTokens、上下文开关、是否设置 Key 和版本前缀。

### 4. 段落与覆盖层

- 段落合并增加列表/编号标记、左边缘对齐、句末标点后接大写字母判断，降低列表、表格误合并。
- `FocusProtector` 缓存加入输入框 frame；输入框拖动、缩放或滚动后不再保护旧矩形。
- 语言包窗口关闭旧窗口前断开 delegate，修复切换语言对时 `onReady` 被清空、准备完成后不重启的问题。
- 覆盖层 `retarget` 把背景色和文字颜色变化纳入判断，主题切换不会保留旧色。

### 5. 缓存与退出

- 翻译记忆文件升级为 version 2，保存插入顺序 `order`；旧文件兼容加载，重启后 FIFO 顺序稳定。目录/文件权限继续为 `0700/0600`。
- 在线 MyMemory 遇 429 时，已有成功条目先返回部分结果并设置冷却；只有空结果才抛冷却错误。
- 内存翻译缓存超过 6000 条时回落到磁盘记忆集合。
- 正常退出同步 `translationMemory.flush()`，最后一次写入不再丢失。

## 验证结果

- `swiftc -parse Sources/*.swift`：通过。
- `build.sh`：编译通过，0 error、0 warning。
- `CacheSelfTest`：`PASS entries=2204 reload=2204 permissions=0600 clear=empty`。
- Keychain 自测：write / read / delete 通过。
- 本地 AI 12 条批量：0.39 秒级完成，分批、短标签、GitHub / iPhone 15 保留均正常。
- 模拟服务持续返回“解释行 + 译文”：只发出 3 个请求后返回，无递归。
- 安装版 `/Applications/ScreenLingo.app`：1.4.1 / build 17，签名校验通过。
- Safari 测试页实机截图：英文段落出现中文原位覆盖，GitHub 和 iPhone 15 保持原文。

## 仍需在目标 Mac 上补跑

- 整页 30 段本地 AI 连续翻译。
- 0.1 秒静止画面、滚动停止后未稳定行补翻。
- 瞬时安全输入/系统弹窗关闭后的覆盖层恢复。
- 在线 MyMemory 429 且前面已有成功条目。
- 本地 AI 中途切应用/停止后的请求取消。
- 输入框 0.5 秒内拖动/缩放。
- 语言对切换、语言包准备完成后自动清缓存/重启。
- 多显示器热插拔 + ad-hoc 签名重授权。

## 安装

1. 下载 `ScreenLingo-1.4.1.dmg`，打开后把 `ScreenLingo.app` 拖进 `/Applications`。
2. 覆盖旧版前先退出正在运行的 ScreenLingo。
3. 因为使用 ad-hoc 签名，覆盖后如果系统设置里屏幕录制开关是开的但仍提示未授权：
   - 完全退出应用；
   - 把 ScreenLingo 的屏幕录制开关关掉再打开；
   - 重新打开应用。
4. 仍不行时执行：

```bash
tccutil reset ScreenCapture com.merryhong.screentranslator
```

5. 重新打开应用并按系统提示允许屏幕录制。

## 文件

- `ScreenLingo-1.4.1.dmg`：推荐安装包。
- `ScreenLingo-1.4.1.zip`：应用压缩包。
- `ScreenLingo-1.4.1-源码.zip`：源码快照。
- `ScreenLingo-1.4.1-全部资料.zip`：源码、安装包、文档、Windows 参考项目报告和运行配置备份。
- `SHA256.txt`：所有发布文件的 SHA256。

版本：`1.4.1 / build 17`。最低系统：macOS 26.0。架构：arm64。
