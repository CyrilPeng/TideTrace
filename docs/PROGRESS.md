# TideTrace · 开发进度

[协作规范](../AGENTS.md) · [路线图](06-delivery.md) · [ADR 0001](adr/0001-baseline.md)

## 当前交接

- 2027-01-03 文档基线已整理。[开发指南](DEVELOPMENT.md) 覆盖 Flutter 工程、离线样刊、公开契约与 SDK，补齐署名专栏和可选权益的跨端验收。参见 [ADR 0004](adr/0004-optional-benefits.md)。仅更新规划与协作材料，未改变代码、契约或发布状态。下一步用同一篇合成周刊验证作者、福利关联与撤稿，再核对无账号阅读。

- SDK 实操已验证。JSON 和脚本两路各跑完 init、check、run、report，均得到两页合成结果。插件在市场仓完成创建、检查、预览、打包、解包与差异对比。X04 仍需独立作者复现，主仓无单独 Dart 插件 CLI。
- 本轮代码核对留下的待办见[开发指南](DEVELOPMENT.md)。S02 搜索默认范围与产品要求有差异。S03 需从业务入口验证同步跟踪。D05 反馈需补 HTTP 拒绝和未知结果。D04 双端 API 判定需用同一案例对齐。F06 设备验收与 X02 正式市场来源仍待落实。
- 本次文档校验执行 `python tools/check_repo.py` 通过。联动功能未实现，TT01–TT06 与 L01 尚需受控实测。

- 2027-01-02 已核对迁移前后的仓库 ID、可见性与主分支提交。[ADR 0003](adr/0003-organization.md) 记录组织归属。仓库检查通过。Flutter 分析无问题，客户端 202 项测试通过。下方旧版本的构建与验收记录保留原提交范围。

- 追加验收：从第三方源仓库删除、取消、同址重装和异址身份冲突均已覆盖，官方频道不提供移除入口。复跑 Flutter 202 项通过，格式、严格分析和仓库检查通过。

- 独立复审修复：阅读修订、离线与撤回、福利跳转与通知、同步写入、第三方源、插件恢复、冷启动与更新目录均已在合成场景回归。未变更公开读取协议主版本、生产身份或发布范围。
- 本机：89 个 Dart 文件格式通过，`flutter analyze --no-pub --fatal-infos` 无问题，`flutter test --no-pub` 201 项通过。受限运行时分析及 24 项测试、构建配置与深链 14 项测试、Schema 与样刊核验、Native 工作流静态校验均通过。

- 当前：M0–M5 可运行原型和本轮修复已通过五端构建及合成验收，共用公开读取契约 1.0.0。首次公开发布仍须通过 L01。
- 负责人：本仓集成人。写入范围：Flutter 客户端、公开读取契约和开发者 SDK。跨仓以 [v1 合成样刊](../contracts/v1/README.md) 与校验清单为准。
- 下一步：安排真机后台与深链、签名、正式域名、试刊部署和恢复验收。
- 验证入口：`python tools/check_repo.py`；[持续检查](../.github/workflows/quality.yml)。检查通过不等于完成产品验收。

## 独立复审交付 · 2027-01-02

- [Native 五端](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53242467504) 与[鸿蒙独立实验](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53242469018) 全部通过。仅交付 `2d1feb8` 的产物，先前 `c450404` 的 Native 任务因已被取代而取消。Flutter 202 项、受限运行时 24 项、CI 配置与深链 14 项均通过。
- 下载核对五端 `1.0.0-dev.1+1` 与独立实验 HAP `0.1.0+1` 的来源、平台、版本、样刊、清单与文件摘要。Windows 实包在本机启动，已加载 Flutter 与 SQLite，连接抽查为 0，随后结束测试进程。未据此判定真机或安装升级通过。
- 官网 `6c10b97` 的首页、福利、事件、下载、站点状态、更新目录及两份深链描述与本机摘要相同。Windows 随包的测试市场索引和 5 份测试制品与插件仓 `c9ffe9e` 一致。正式市场仍为空。联合发布须另行满足 L01。

## 先前本地候选验证

- `9cc31e2` 的 [Native 五端](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53161079867) 与[鸿蒙独立样品](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53161081522) 已通过。iOS 模拟器和设备构建均通过，六份制品已核验来源与摘要。Windows 实包启动后响应正常，抽查时进程 TCP 连接为 0。
- 最终 `flutter analyze --no-pub --fatal-infos` 零问题，`flutter test --no-pub` 通过 154 项。官网 `ba90809` 已验证演示和生产模式，市场 `d6bc728` 已验证生产审核历史与频道隔离。
- 受限运行时：`dart analyze` 无问题，`dart test`：23 项通过，覆盖越权、资源超限、取消和隔离。
- `python contracts/verify.py`：14 条合成内容通过；`python tools/verify_schema.py`：公开 Schema 通过。
- `dart format --output=none --set-exit-if-changed lib test` 检查 86 个 Dart 文件，格式一致。仓库检查通过。
- 本地测试使用内存数据库和合成传输。Drift 在双端同步测试中打印多实例诊断警告。

## 原型联合验收

- 最终 Native 输入提交 `139557f` 的 [Native 工作流](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53147777457) 五端全部通过；制品 manifest 均绑定对应完整提交，未签名与调试属性没有被描述为正式发布。
- Windows x64 CI 制品已在本机核对 SHA256 并真实启动：进程持续响应，离线窗口标题为 `TideTrace`，检查时 TCP 连接为 0；[鸿蒙实验工作流](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53147799777) 已生成未签名样品 HAP。
- 125% Windows DPI 实屏复核确认右侧圆角、边距、尾部图标和窗口底边完整。截图工具必须声明 DPI 感知，否则可能把 DPI 虚拟化造成的缺边误报为布局裁切。
- 独立视觉检查覆盖三档宽度、五套主题、明暗模式和首页/事件/福利/工坊/设置，共 150 张截图，未发现可确认的视觉或交互阻塞；可重复测试位于 `apps/tidetrace/test/visual_qa_test.dart`。
- Flutter 测试字体不能证明真实中文字形与细粒度换行；通知瞬时遮挡、大字体短行和真机字体仍需在 L01 继续检查。Web、Server、Plugins 的测试与浏览器验收分别记录在各仓 `docs/PROGRESS.md`。

## 阶段记录

| 阶段 | 状态 | 证据与待办 |
| --- | --- | --- |
| M0 技术验证 | 本地与 CI 通过 | 契约、持久化、五主题、双路线运行时与插件宿主已重放；五端和鸿蒙结果见 Actions |
| M1 基础架构 | 本地与 CI 通过 | Flutter 工程、Drift、Dio、Riverpod、路由与五主题共用状态；115 项客户端测试通过 |
| M2 核心业务 | 合成场景通过 | 官方频道、阅读、福利、事件、更正与撤回使用同一批样刊；真实出版由服务端联合验证 |
| M3 完整阅读体验 | 合成场景通过 | RSS/Atom/OPML、搜索、收藏、WebDAV 双端合并、备份恢复及官方关闭后的隐私启动已覆盖 |
| M4 完整扩展生态 | 本地联调通过 | Source/Plugin SDK、仓库与本地分发边界、市场生命周期、AI 工坊和受限脚本均有测试 |
| M5 联合验收 | 原型通过，正式发布待 L01 | 五端 CI、鸿蒙实验、浏览器联调、候选制品核对和 Windows 启动冒烟已执行；真机、签名、正式域名与生产恢复另行验收 |

更新阶段时写明已交付行为、可重复的命令或运行记录、失败与下一步。不得用“完成开发”代替真机验证、生产验收或正式发布。

## 生产闭环增量验证

- 首次增量提交 `b8553ab` 的 [Native 运行](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53157387400) 通过 Android、Linux、Windows 和 macOS。iOS 模拟器在 CocoaPods 校验 TSBackgroundFetch 静态框架时失败，后续提交改用显式静态链接。[鸿蒙实验](https://github.com/KnowAndShare-Dev/TideTrace/actions/runs/53158052404) 生成的独立 HAP 已核对摘要。
- 增加前后台并发通知、首页失败后撤回、详情 410、先领取再开提醒、统计发送中撤销与重新授权、插件回退和频道独立性回归。Windows 首次增量制品已实际启动并核对 SHA-256。

- 福利提醒支持权限申请、修订去重、静默、截止、取消关注、已领取、后台官方/自建补查和通知深链；桌面与后台能力限制在界面和 ADR 0002 中明确，不以模拟结果替代真机。
- 更新服务严格解析官网目录，支持 SemVer、实际 ABI、通用 macOS 架构和商店/直装隔离。统计默认关闭、绑定接收方、七天保留，撤回或换接收方清空队列，统计与下载/领取失败互不影响。
- 生产插件频道与测试、本地身份分离，支持审核证据、撤回、恢复与权限确认；生产 origin 和索引仍为空，未宣称数字签名或正式上架。
- `flutter analyze --no-pub --fatal-infos` 为 0 问题，`flutter test --no-pub` 为 140 项通过，运行时 23 项通过，CI 配置与原生深链脚本 13 项通过。150 场景视觉矩阵显式使用 10 分钟超时，避免默认 3 分钟超时中断其他并发测试。
- 跨仓复验：Server 37 项后端与 11 项 Studio 单测通过，Web 35 项单测及 34 页/53 目标通过，Plugins 35 项 Python 与 7 项 Node 测试通过。上述均为提交前本机结果，新提交的云端构建与部署状态另行记录。
- 真实系统通知、iOS/Android 后台、App Links、正式签名、生产模型与来源、插件真实审批和完整鸿蒙客户端仍未验收；独立 Studio 新增截图检查结论记录于服务端看板。
