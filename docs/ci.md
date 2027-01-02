# 潮迹客户端构建验证

[V01、F02、F03、F06 验收](06-delivery.md)按提交记录构建、设备试用与公开安装结果。两个工作流仅生成短期 Actions Artifacts。使用测试标识 `dev.cyrilpeng.lab.tidetrace`，签名和分发资格另验。

## 五端客户端

iOS 的最低版本为 13.0。Runner 通过 CocoaPods 静态链接插件，以兼容后台刷新依赖的 TSBackgroundFetch.xcframework。CI 依次编译模拟器和未签名设备应用。

[Native](../.github/workflows/native.yml) 响应客户端相关 PR、主线提交和手动运行。PR 验证 GitHub 生成的合并提交。手动运行勾选 `cold` 可跳过 Flutter、Pub 和 Gradle 缓存。五个任务各自检出事件 SHA，使用官方 Flutter 3.41.6、Dart 3.11.4 和仓库根 `pubspec.lock`，从 `apps/tidetrace` 执行 `flutter pub get --enforce-lockfile`。Linux 另跑配置脚本单测、格式、分析和 Flutter 测试。

### 编译时客户端配置

Linux 任务还在 `packages/tidetrace_runtime` 独立执行格式、静态分析和 `dart test`。脚本安装前的语法校验和执行预算与客户端集成测试一同阻断不合格构建。

五端构建统一使用 `--dart-define-from-file` 读取临时 JSON 文件，不把配置拼接成 Bash 或 PowerShell 源码。文件只含字符串定义，其中 `TIDETRACE_VERSION` 来自 `apps/tidetrace/pubspec.yaml` 的版本名并去掉 `+buildNumber`，保留预发布后缀；`TIDETRACE_COMMIT` 是当前 `github.sha`。制品清单仍保留完整 Pub 版本。

- PR、主线提交以及手动选择 `sample` 时，只生成版本与提交定义，不读取仓库变量或秘密，客户端继续使用完全离线的合成样刊。
- 手动选择 `configured-lab` 时，仅从同名 Repository Variables 读取 `TIDETRACE_API`、`TIDETRACE_SITE`、`TIDETRACE_FEEDBACK`、`TIDETRACE_MARKET`、`TIDETRACE_UPDATES`。API 与 SITE 必填，其余可留空；缺失或格式错误会在构建前明确失败。
- `configured-lab` 还支持通过仓库变量 `TIDETRACE_UPDATE_CHANNEL` 选择检查更新的渠道。默认 `direct` 表示官网直装，`store` 用于演练商店更新。其他取值会使配置检查失败。
- 所有服务地址必须是公开 HTTPS 根地址，不得包含凭据、空白、路径、查询或片段；拒绝 `.example`、localhost、本地域名、私网及其他非公开 IP。地址属于构建标识而非秘密，不得改用 Secrets 注入令牌。
- `configured-lab` 还会把 `TIDETRACE_SITE` 的公开域名写入 Android 深链过滤器和 Apple Associated Domains 临时构建文件。四处声明必须同时匹配且仍含唯一示例占位才会修改；IP、非 443 端口、示例域名、文件缺失或已配置状态都会失败。`sample` 不执行此步骤，也不读取仓库变量。
- `configured-lab` 仍使用测试应用标识和原有临时调试、无签名或 ad-hoc 签名语义，只产生 LAB 候选。它不代表生产验收、公开下载或部署，也不会自动执行这些操作。

配置逻辑可在本机隔离验证，不会构建安装包：

```sh
python3 tools/ci/test_client_config.py
python3 tools/ci/test_native_links.py
```

深链域名注入只保证构建声明一致。正式启用仍须部署匹配应用身份与签名指纹的 `assetlinks.json` 和 `apple-app-site-association`，并在真机验证已安装、未安装和唤起失败路径。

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
