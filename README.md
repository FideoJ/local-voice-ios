# LocalVoice (iOS)

纯本地离线 iOS 语音输入工具，基于 `sherpa-onnx` 支持多款社区顶级端侧模型（默认 **Qwen3-ASR 0.6B**，可选 **FunASR-Nano** / **SenseVoice-Small**），专为**中文口述 + 英文技术术语**设计，支持 iPhone 15 Pro / 16 Pro 侧边**操作按钮（Action Button）**一键触发，识别结果自动写入剪贴板。

## 特性

- **多引擎一键切换（100% 离线）**：
  - **Qwen3-ASR 0.6B（推荐 · 2026 最强端侧）**：~941 MB，阿里通义 Qwen3 架构，中英混说、自然标点与口音容错能力大幅领先 SenseVoice，支持 **LLM 原生热词提示**。
  - **FunASR-Nano（阿里 LLM-ASR）**：~963 MB，SenseVoice 编码器 + Qwen3-0.6B 解码器，方言/口音与术语热词表现极佳。
  - **SenseVoice-Small（轻量极速）**：~229 MB，占内存最小、响应最快，可作为低负载兜底。
- **双层热词纠偏**：
  - **LLM 原生热词**：直接输入常用英文术语，实时注入 Qwen3-ASR / FunASR-Nano 解码器；
  - **后处理替换规则**：支持精确与正则替换兜底。
- **音质与长语音优化**：启用 iOS 人声增益 + 峰值归一化（适合工位小声口述）、超 22 秒自动按停顿分段防截断、支持「强制使用 iPhone 内置麦」（戴蓝牙耳机听歌时不切通话模式）。
- **Action Button 原生联动**：内置 `AppIntents`（`开始离线语音输入`），绑定到 iPhone 操作按钮后长按即录，识别完自动写入剪贴板。

## 构建说明（纯 GitHub Actions，免本地 Xcode）

1. 推送代码至 `main` 分支后，`.github/workflows/build-ios.yml` 自动使用 `macos-15` + `XcodeGen` 编译出未签名的 `LocalVoice.ipa` 并发布至 **Releases (`latest-build`)**。
2. 在 iPhone 上用 **SideStore**（或 AltStore）打开下载的 `LocalVoice.ipa` 即可自签安装（覆盖安装不会丢失已下载的模型与热词）。

## 绑定操作按钮（iPhone 15 Pro / 16 Pro）

1. 打开 iPhone **设置 → 操作按钮**；
2. 滑动到 **快捷指令** → 选择 **LocalVoice → 开始离线语音输入**；
3. 之后在任意 App 中长按侧边操作按钮即可直接弹出 LocalVoice 开始离线录音，说完点一下（或开启「静音自动停」）即自动复制到剪贴板。
