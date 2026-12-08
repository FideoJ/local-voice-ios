# LocalVoice (iOS)

纯本地离线 iOS 语音输入工具，基于 `sherpa-onnx` + 阿里 `SenseVoice-Small`（int8 量化），专为**中文口述 + 英文技术术语**设计，支持 iPhone 15 Pro / 16 Pro 侧边**操作按钮（Action Button）**一键触发，识别结果自动写入剪贴板。

## 特性

- **100% 离线运行**：首次打开从镜像站下载一次 `SenseVoice-Small` 模型（~228 MB）到本地沙盒，之后彻底离线，不上传音频或文字。
- **轻量安装包**：`.ipa` 不内嵌模型权重，方便 GitHub Actions 自动编译与 SideStore 侧载。
- **Action Button 原生联动**：内置 `AppIntents`（`开始离线语音输入`），绑定到 iPhone 操作按钮后长按即录。
- **自定义热词 / 术语纠错**：App 内直接增删改中英文术语替换表（支持正则与词边界保护），保存即生效。
- **静音自动停止（可选）+ 自动复制剪贴板 + 内置诊断日志页**（无需连 MacBook 也能排障）。

## 构建说明（纯 GitHub Actions，免本地 Xcode）

1. 将 [`ci/build-ios.yml`](ci/build-ios.yml) 复制为仓库的 `.github/workflows/build-ios.yml`（可直接在 GitHub 网页 `Actions → set up a workflow yourself` 粘贴保存）。
2. Workflow 运行完成后，会自动将未签名的 `LocalVoice.ipa` 上传至 **Actions Artifacts** 与 **Releases (`latest-build`)**。
3. 在 iPhone 上用 **SideStore**（或 AltStore）打开下载的 `LocalVoice.ipa` 即可自签安装（免费 Apple ID 每 7 天在手机上连 Wi-Fi 一键续签）。

## 绑定操作按钮（iPhone 15 Pro / 16 Pro）

1. 打开 iPhone **设置 → 操作按钮**；
2. 滑动到 **快捷指令** → 选择 **LocalVoice → 开始离线语音输入**；
3. 之后在任意 App 中长按侧边操作按钮即可直接弹出 LocalVoice 开始离线录音，说完点一下（或开启「静音自动停」）即自动复制到剪贴板。
