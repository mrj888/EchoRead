# 阅声 EchoRead

SwiftUI 原生阅读器 M0 工程。支持目标：iOS/iPadOS 17+、macOS 14+。

打开 `EchoRead.xcodeproj`，选择 EchoRead scheme 和 My Mac / iPhone Simulator。核心是本地 Swift Package `EchoReadKit`；ZIPFoundation 固定 0.9.20。首次解析依赖需要网络，运行不依赖服务端。

```sh
swift build
swift test
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

安装完整 Xcode 后，在 Xcode Settings > Locations 选择 Command Line Tools，并安装 iOS Simulator runtime。UI测试选择实际可用模拟器或 My Mac；核心单元测试也可打开 Package.swift 后在 EchoReadPackage scheme 执行。

`project.yml` 是 XcodeGen 工程配置；修改配置后 `xcodegen generate`。已生成 xcodeproj，不要求用户安装 XcodeGen 才能打开。

书架目前为空；“技术验证”可以临时打开真实 EPUB/PDF、显示内容、试播系统语音、查看范围回调、对输入文本执行中文/英文 FTS5 搜索。EPUB 探针能读未加密 XHTML/HTML spine，并用 EPUB 3 nav 或 EPUB 2 NCX 给章节标题；没有目录时仍显示“第 N 节”。不会假装已实现完整书库导入。样本在 `Tests/Fixtures`。

进度、限制和验收证据见 [Docs/STATUS.md](Docs/STATUS.md)。

仅有 Command Line Tools 时，可验证核心：
```sh
swift run --package-path Verification Verify "$PWD/Tests/Fixtures"
```
此命令通过不等于完整 App 或 XCTest 验收通过。当前完整构建受 SwiftDataMacros 和 Xcode 缺失阻断。

云端验收配置：`.github/workflows/m0.yml` 使用 GitHub Actions macOS 构建机。发往 `main` 的 pull request 会运行 **EchoRead M0 validation**，也可以手动触发。不需要本机先装 Xcode。私有仓库会使用账号的 Actions 额度。

本地统一验收：`Scripts/verify-m0.sh`；仅验证核心：`Scripts/verify-m0.sh --core-only`。脚本日志默认保存至 `Artifacts/Verification/`，人工验收清单见 `Docs/M0-MANUAL-CHECKLIST.md`。
