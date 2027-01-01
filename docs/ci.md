# 潮迹客户端构建验证

[V01、F02、F03、F06 验收](06-delivery.md)按提交记录构建、设备试用与公开安装结果。两个工作流仅生成短期 Actions Artifacts。使用测试标识 `dev.cyrilpeng.lab.tidetrace`，签名和分发资格另验。

## 五端客户端

[Native](../.github/workflows/native.yml) 响应客户端相关 PR、主线提交和手动运行。PR 验证 GitHub 生成的合并提交。手动运行勾选 `cold` 可跳过 Flutter、Pub 和 Gradle 缓存。五个任务各自检出事件 SHA，使用官方 Flutter 3.41.6、Dart 3.11.4 和仓库根 `pubspec.lock`，从 `apps/tidetrace` 执行 `flutter pub get --enforce-lockfile`。Linux 另跑格式、分析和 Flutter 测试。

| 平台 | Runner | 构建与核验 |
| --- | --- | --- |
| Android | ubuntu-24.04 | JDK 17、SDK 36、NDK 28.2.13676358。校验 Debug APK 的测试包名与临时调试签名。不同运行的调试密钥可变，升级需另验。 |
| Linux | ubuntu-24.04 | 检查 x64 Release 目录内的程序、引擎、AOT 库和动态链接依赖。 |
| Windows | windows-2025 | 检查 x64 Release 目录内的 EXE、Flutter DLL 和 AOT 数据，保留完整运行目录。 |
| macOS | macos-15 | Xcode 26.3。核对 Release 应用标识、主程序、实际架构和签名状态。 |
| iOS | macos-15 | Xcode 26.3。先编译 Debug 模拟器，再核验并归档关闭签名的 Release 设备应用。 |

在同一运行中核对五端产物的 `manifest.json`、提交、锁文件摘要、版本、目标架构和工具链。Apple 构建使用三段数字版本，清单同时保留 Dart 预发布版本。解开 Actions 下载的外层压缩包后，在清单所在目录运行 `sha256sum -c SHA256SUMS` 或 `shasum -a 256 -c SHA256SUMS`。摘要用于核对下载内容，来源以对应的 Actions 运行和提交为准。缺包、校验失败、混版或任务被跳过时，五端验收仍待完成。

SDK 缓存按系统、架构、Flutter 提交和目标分开；Pub 缓存由固定版本的 Flutter Action 附加锁文件摘要。Gradle 缓存依据工作区根锁、Android 模块配置和 Wrapper 更新。构建目录和 `.dart_tool` 每次重新生成。

## 鸿蒙实验

[Harmony](../.github/workflows/harmony.yml) 仅手动触发。在临时目录使用 CPF Flutter `3.41.9+ohos-1.0.2`、独立 Pub 缓存和 API 26 命令行工具。工具链固定到 Git 提交及[社区镜像](https://github.com/zhongdaiqi/command-line-tools-for-hmos/releases/tag/clt-26.0.0.851)合并包的 SHA-256。下载、摘要、工具版本或 API 不符时停止。

实验入口只用 Flutter SDK 读取同一提交的客户端合成样刊。验收要求恰好生成一个未签名 ARM64 HAP，检查包名、API、引擎、应用库及内嵌样刊。结果只覆盖这条实验路径，单列于五端结果之外。Drift 和 SQLite、安全存储、浏览器、文件、通知、脚本隔离和实际客户端接入仍待验证。

## 安装与发布条件

- Apple 端的 `flutter_secure_storage` 需按插件要求配置 Keychain Sharing，并在签名设备上验证写入、退出、重启和读回。macOS 官网安装另验 Developer ID 签名和公证。
- iOS 真机试用需要匹配的 App ID、开发证书、设备和描述文件。面向公众时另核发行身份、渠道、地区、更新和 GPLv3 兼容性。TestFlight 构建有效期最多 90 天。第三方脚本和插件须核对 Apple 2.5.2、4.7 条款，涉及中国大陆新闻内容时核对备案和许可。[测试分发](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) · [审核指南](https://developer.apple.com/app-store/review/guidelines/) · [地区要求](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/)
- 鸿蒙真机试用需为测试设备授权并签名，另记签后摘要。按 F03 记录机型、系统和阅读、收藏、离线重开结果。五端和鸿蒙的设备验收、正式签名、公证与发布均独立于这些构建检查。
