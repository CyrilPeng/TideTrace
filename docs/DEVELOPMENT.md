# 潮迹客户端开发指南

2027-01-03 · 代码基线 `b665d12` · 公开读取契约 `1.0.0`

本仓维护 Flutter 客户端、公开读取契约、Source SDK、Plugin SDK 和受限运行时。第一次接手先读[项目说明](../README.md)、[协作约定](../AGENTS.md)、[阶段看板](PROGRESS.md)、[基线决策](adr/0001-baseline.md)和[验收计划](06-delivery.md)。本轮新增[跨端约定 TT01–TT06](17-integration.md)和[可选活动决策](adr/0004-optional-benefits.md)，用于指导开发与补测。

| 判断 | 当前依据 |
| --- | --- |
| 已实现 | 默认离线样刊可以走通阅读、福利筛选和本机操作。已有私人订阅、备份与同步、扩展宿主、工坊、福利提醒和主动检查更新的代码 |
| 已验证 | 看板记录了特定提交的合成回归和五端构建。换提交、身份、素材或平台须重验，历史结果只适用于对应候选 |
| 已决待开发 | 独立署名专栏和可选知享账号权益联动。当前没有正式活动的授权、发券、查券或核销实现 |
| 发布状态 | 客户端为开发候选，五端公开安装、真实内容与联合首发仍待 L01。产品首发版本、应用构建号、契约版本和本机库版本各自管理 |

## 在干净工作区复现

使用 Git、Python 3 和 Flutter 3.41.6 自带的 Dart。根 [Pub 工作区](../pubspec.yaml)要求 Dart `^3.11.0`，依赖以[根锁文件](../pubspec.lock)为准。[质量工作流](../.github/workflows/quality.yml)的 Schema 步骤用 Python 3.13 和 `jsonschema[format]==4.25.1`。准备好工具及依赖后，不需要账号、密钥、另一仓库或在线服务。

从仓库根目录执行。依赖已按锁文件就绪时可跳过解析。离线缓存不全时先记录缺失项，保留锁文件。

```sh
python tools/check_repo.py
python contracts/verify.py
python tools/verify_schema.py
flutter pub get --enforce-lockfile
cd apps/tidetrace
flutter test --no-pub test/app_test.dart test/edition_test.dart
```

- [app_test.dart](../apps/tidetrace/test/app_test.dart) 的 `fixture()` 用内存库、禁止联网的传输和关闭周期计时的模型。用 IDE 调试该测试，在 `ReaderModel.initialize`、`detail` 和 `viewed` 停下，确认冷启动链接只入栈一次，返回可见样刊。宽屏另核列表与正文共存。
- [edition_test.dart](../apps/tidetrace/test/edition_test.dart) 核对[随包资源](../apps/tidetrace/assets/sample/edition.json)与[主样刊](../contracts/v1/fixtures/edition.json)逐字节一致。用 `signal` 读事件，`letter` 查观点署名，`starport` 与 `cloud-chat` 对照 API 与网页权益，`retired` 查撤回。它们都是合成标识。
- 查时效问题时给测试模型注入时钟，采用[失败用例](../contracts/v1/fixtures/cases.json)里的 `at`，每次从干净输入只替换一个路径。真实运行用设备时钟，样刊可能已过期。联网配置失败时保留本空间缓存或错误状态，禁止切到样刊假报刷新成功。
- 设备调试使用[Native 工作流](../.github/workflows/native.yml)指定提交的制品，核对清单后按[持续构建](ci.md)验证。公开仓库安装包只在 GitHub Actions 生成。手动 `configured-lab` 至少需要 `TIDETRACE_API` 和 `TIDETRACE_SITE`，分别指定公开读取与网页来源。详见[配置校验](../tools/ci/client_config.py)，不能把凭据写入构建参数。

## 从入口追到数据

### 启动、导航与持久化

1. [main.dart](../apps/tidetrace/lib/main.dart) 的 `TideBootstrap` 读取[编译配置](../apps/tidetrace/lib/core/config.dart)，打开 `LocalStore`，创建 `Network` 和 `ReaderModel`，加载插件及源控制器。没有读取入口时首次载入带演示标识的样刊。启动异常显示重试，保留原库。
2. [app.dart](../apps/tidetrace/lib/app.dart) 用 Riverpod 注入三个模型，GoRouter 保留首页、订阅、福利、发现、我的各自导航栈。详情按空间和内容 ID 定位。启动与回前台尝试自动刷新，受阅读设置控制。[设计层](../apps/tidetrace/lib/design/)把内置主题和已授权外观叠加到同一份状态上。
3. [reader.dart](../apps/tidetrace/lib/core/reader.dart) 串行处理用户写入，持久化成功后再更新视图。[store.dart](../apps/tidetrace/lib/core/store.dart) 用 Drift 和 SQLite 存储 `records` 并维护 `search_index`。当前库版本为 2，已有从 1 重建索引的迁移。启动失败先检查存储空间与版本，禁止清库重试。F05 还需中断、空间不足及恢复或导出实测。
4. [network.dart](../apps/tidetrace/lib/core/network.dart) 通过 `Transport` 隔离 Dio，限制响应体、超时与跳转。调用者按用途传入请求头并判断状态。`fetch` 返回响应不代表写入成功。公共读取、私人源、自建服务、WebDAV、模型和反馈分别授权，诊断只保留脱敏错误。

### 官方阅读与私人资料

| 入口和代码 | 数据如何变化 | 失败时检查 |
| --- | --- | --- |
| [首页](../apps/tidetrace/lib/reading/home.dart)、[列表选择](../apps/tidetrace/lib/reading/catalog.dart)、[往期](../apps/tidetrace/lib/reading/archives.dart) | `NewsFeed` 从当前期次取精选、频道和事件热榜。往期来自本机存档 | 相冲突或超期的头条不生效，样本不足不造排名。屏蔽分类、关闭自动刷新后按 H01–H03、U01 重查 |
| [详情](../apps/tidetrace/lib/reading/article.dart)、[发现](../apps/tidetrace/lib/reading/discover.dart)、[消息](../apps/tidetrace/lib/reading/messages.dart) | 原生内容块展示署名、披露、出处和更正。事件按时间倒序，比较已读修订。消息区分公告、创始人动态和更新 | R01–R02、E01、P02 检查预加载不清增量、旧稿不覆盖新稿、关闭横幅后消息仍可找回。只有链接时保留来源，不能补造全文 |
| [我的](../apps/tidetrace/lib/reading/library.dart)、[收藏等列表](../apps/tidetrace/lib/reading/collections.dart)、[本地搜索](../apps/tidetrace/lib/reading/search.dart) | 收藏、稍后读、主动离线、历史和进度分别记录。离线读取以保存的修订为准 | R01、S02 检查撤回占位、离线重开与清理互不误删。当前搜索初值为 `all`，[产品要求](01-product.md)的默认当前空间仍需对齐 |
| [订阅](../apps/tidetrace/lib/reading/subscriptions.dart)、[解析和刷新](../apps/tidetrace/lib/feeds/) | 按[导入规则](feed-import.md)预览 OPML、规范地址、去重分组，直连 RSS、Atom、JSON Feed。本机转换正文 | S01、R03 注入坏地址、拒绝访问和提取失败。保留成功项与原网页，不绕过访问控制。官方频道不进入私人订阅或导出 |
| [备份界面](../apps/tidetrace/lib/reading/sync.dart)、[SyncEngine](../apps/tidetrace/lib/sync/sync.dart) | [WebDAV](sync.md)用已存在的 HTTPS 目录、强 ETag 和条件写。预览后确认，仅合并订阅与收藏投影。明文备份另含稍后读和内置主题偏好 | S02–S03 交换双端顺序、丢回执、抢写、删除后旧机上线。读失败不能当空目录，冲突待用户处理。换目标重新预览，凭据、通知授权与统计选择不随文件迁移 |

**公开读取的调试顺序**见[快照基线](../contracts/v1/README.md)。[协议说明](04-protocol.md)含草案，线上可用性另验。离线总包供重放，联网读取分文件进行。

1. [ReadingService](../apps/tidetrace/lib/core/official.dart) 按空间合并刷新，从配置的来源读取 `/v1/manifest.json`。[IssueManifest](../apps/tidetrace/lib/core/edition.dart) 检查主版本、序号与同源路径。304 复用已有期次，仍按当前时间计算有效性。
2. 先独立落撤回，再取同批首页。校验通过才用 `commitEdition` 切换。损坏首页保留上一完整期及新撤回。遇到未知条目类型跳过，未知主版本、倒退或跨源索引拒绝。
3. 按 `Story.key` 隔离空间，同一 ID 的不同修订分开核对。先找可用缓存，按需取 `/v1/items/{id}/{revision}.json`。404 暂时不可用，410 写入撤回并使旧缓存失效。离线、搜索、收藏、备份和迟到响应均不得恢复已撤正文。
4. 官方、自建和样刊分空间保存。自建从[服务管理](../apps/tidetrace/lib/reading/settings.dart)登记，凭公开协议独立工作。响应自称官方、作者同名或 ID 相同均不能提升权限。按 F04、P03–P06、V01、X01 交叉重放。

### 福利雷达与系统能力

- [福利列表](../apps/tidetrace/lib/reading/benefits.dart)经 `RadarFilter.apply` 筛选和排序。详情先展示地区、平台、条件、支付与续费要求、核实时间、截止、历史及披露。D01–D04、B01–B02 要分别核实网页资格、API 能力与工坊任务实测。
- D04 联调要用相同卡片对照两端。当前 `Deal.isApi` 接受非空协议或 API 能力标识，Web 详情依据能力标识。App 另按任务实测状态和有效期筛选主题，Web 仍保守标为待验证。按[福利要求](10-benefits.md)补测仅声明协议、仅支持其他任务和验证过期，不能直接宣称工坊可用。
- 现有普通福利按 `Deal.status` 和 `destination` 判定。须已核实、已到核实时间、有安全入口，且早于核实失效与活动截止中较早者。确认外跳后 `verifyDeal` 重读本机最新卡片，再核对撤回、时间与目标。它不查询提供方库存。样刊仅预览，旧副本、暂停或失效不得从正文和出处绕行。
- `following` 是关注，`claims` 是手动记录，`reminders` 是提醒。打开链接不替用户标记，手动标记不能证明到账。[提醒控制器](../apps/tidetrace/lib/core/notifications.dart)要求关注和系统授权，按修订去重、静默顺延并复核时效。已领停止截止提醒，取消关注或撤回要撤销排期。[平台实现](../apps/tidetrace/lib/core/notifications_platform.dart)仅在 Android、iOS 尝试后台补查，限有效配置及相关提醒来源。Linux 跳过截止排期，Windows 要求包身份。拒绝权限仍可阅读。
- D05 仅允许正式官方空间提交公开线索。现有 [反馈测试](../apps/tidetrace/test/article_feedback_test.dart)覆盖发送范围，详情的 `_feedback` 尚未检查返回状态。补测拒绝、限流、服务错误和结果未知，要求保留输入且不报成功。线索待核实才形成修订。
- D03、F06 分别测网页与通知冷启动。`ReaderConfig.linkedItem` 识别配置站点的 HTTPS 路径或 `tidetrace` 自定义协议，仅接受 `deals`、`article`、`event` 和合法 ID，拒绝查询、片段和用户信息。网页链接打开主空间，通知从 `NotificationTarget` 取原空间。`_ReaderRoute` 找不到本机条目时显示不可用。登录回调、作者页与领取动作均不属于此路由。
- [统计](../apps/tidetrace/lib/core/analytics.dart)默认关闭，按接收方授权，仅汇总允许的公开计数。撤回或接收方改变时取消并清空旧队列，发送失败不阻塞阅读。点击、反馈、到账分开核对，遵守[隐私约定](11-sync-privacy.md)。
- [关于页](../apps/tidetrace/lib/reading/settings.dart)主动触发[检查更新](../apps/tidetrace/lib/core/updates.dart)，按平台、实际架构、渠道和 SemVer 查 `/v1/releases.json`，只引导用户打开对应页面。F06 要覆盖损坏目录、错误渠道和无法连接，均不得自动安装。

### 扩展、插件与工坊

| 工作 | 从哪里跟踪 | 必须保持的边界 |
| --- | --- | --- |
| X01、X04 第三方源 | [源管理](../apps/tidetrace/lib/reading/sources.dart) → [SourceController](../apps/tidetrace/lib/sources/source_controller.dart) → [宿主](../apps/tidetrace/lib/sources/host.dart)和[读取器](../apps/tidetrace/lib/sources/reader.dart) | 只从用户自选仓库安装。声明式 JSON 与受限 JavaScript 分开确认，新增域或转脚本必须重获授权。移除仓库清安装、授权和分页，保留文章、收藏与必要身份绑定。重装重新确认 |
| V01、X01 受限运行时 | [ScriptRuntime](../packages/tidetrace_runtime/lib/tidetrace_runtime.dart)与[语法和预算](runtime.md) | 宿主裁剪 JSON 输入、代办允许的请求并复核输出。非法语法、超限、超时、取消只结束当前任务。不得把正文当脚本或静默扩大能力 |
| X02 功能插件 | [市场界面](../apps/tidetrace/lib/reading/plugins.dart) → [控制器](../apps/tidetrace/lib/extensions/extension_controller.dart) → [索引](../apps/tidetrace/lib/extensions/market.dart)和[PluginHost](../apps/tidetrace/lib/extensions/plugin_host.dart) | 正式、测试、开发者本地安装分开保存身份与授权。核验平台、宿主、版本、审核状态、原始大小和摘要。拒绝扩权保留旧版，撤回立即停用，只回退至仍获准且兼容的制品。分享工具失效用内置分享 |
| X03、AI01、AI03、AI04 工坊 | [项目界面](../apps/tidetrace/lib/reading/workshop.dart)、[模型设置](../apps/tidetrace/lib/reading/ai_settings.dart)、[项目校验](../apps/tidetrace/lib/extensions/project.dart)、[模型适配](../apps/tidetrace/lib/extensions/workshop_model.dart) | 主题和分享模板可离线编辑、预览与导出。密钥由宿主管理，用户逐次确认接收方。取消、坏参数或断网保留有效项目，允许手改。生成不自动授权、执行或投稿。活动券不能充作工坊 API 额度 |

开发来源可按[Source SDK](source-sdk.md)从 [CLI](../apps/tidetrace/bin/tidetrace_source.dart) 的 `init`、`check`、`run`、`report` 重放合成分页和详情。`run` 当前用内置样例，最多重放两页，不接受指定页的操作约定。插件先看[SDK 说明](plugin-sdk.md)和[实际导出](../apps/tidetrace/lib/extensions/plugin_sdk.dart)。当前 `bin` 只有来源工具，插件作者使用插件市场仓库的 Python 命令。X04 的双工具独立复现仍待完成。

## 本轮已决行为与建议切片

以[跨端约定](17-integration.md)划分事实归属，TT 编号与原有用例一起验收。下列目标尚未完成联调。切片顺序是建议，现有 v1 不承担个人权益写入。先按[协作协议](COLLABORATION.md)确认可观察行为、失败样例与授权边界，再评审接口。禁止直接把 `claim_url`、内容块、推送载荷或市场清单解释为发券指令。

### TT01 先交付可匿名阅读的专栏

| 顺序与依赖 | 建议改动落点 | 验收 |
| --- | --- | --- |
| 先对齐原创样稿与修订 | 按[署名规则](05-editorial.md)沿用官方原创 Markdown 出版流程。潮迹首发时 App 只读已审核内容块，与官网原文、RSS 共用内容 ID、修订链和永久原文链接。其他站点首发时只接入获准导读和来源链接 | P01、P04、P06、R02 核对初版、纠错和撤回。更正保留首发时间，撤回从往期、搜索、消息与离线副本同步失效 |
| 有署名样稿后接入口 | 现有详情展示署名，消息有创始人分类，关于页已有「知享造物局出品 · 独立开发者 CyrilPeng」。待从官方频道和作者主页进入同一「知享造物局」专栏，补作者链接、最新一期、加更、往期和自愿关注。保留五个主导航 | P02、U01、W01 逐项核对。允许关闭创始人动态入口。发布、置顶、消息、系统通知分别控制。关注福利不自动关注作者 |
| 有关联资源后接雷达 | CyrilPeng 署名的《这周还值得领吗？》复核上期推荐并实测新资源，说明适用对象、可跳过人群、限制和利益关系。《造物手记》记录开发，加更不改正刊期号。雷达只链接相关一期 | B01、D02、E01 对照写作时判断与核实日期、福利当前状态和变化记录。区分个人实测、编辑核验、观点和公告。资源条件变化立即修原条目，失效停领，旧文保留修订说明 |

专栏不依赖登录或发券。未支持专栏的旧客户端应能按已有原创或观点阅读，缺少增强入口时保留公开原文。不能因新展示需要改变旧类型含义，也不能向私人订阅插入官方稿件。

### 再接可选领取

**TT02 匿名阅读与授权**。普通公开福利按现有提供方规则直达。联合福利披露提供方、实际条件和关系，仅已确认的专属活动进入「知享专属」。展示名称、普通链接、合作标识及自建的同名条目均不能授予官方能力。下表仅针对自营 Meme Forge 创作券。

| 步骤与依赖 | 客户端应有行为 | 合成验收与失败处理 |
| --- | --- | --- |
| 公开详情先行 | 匿名查看条件、各渠道可核实的状态和依据。安装、阅读、关注、分享、登录和同意授权均不占位、不发券 | D03、W01、U02 用无账号、拒绝授权、活动结束和服务中断走查。保留原资源、历史和其他已核实福利。库存未知时不承诺可领 |
| 经评审的应用授权可用后 | 仅在主动使用个人权益时说明知享账号、发起产品、所需权限和返回目标。既有会话只能省去重复验证，不替代首次授权。按产品首次授权，有效且范围不变可复用，扩权另问。会话和用户标识按产品隔离 | F04、P05 测取消、过期、切错账号和撤销。允许切换或退出，禁止合并、划转或静默重登。撤销后停止该应用新查询、领取和消费，已受理任务按原记录交付或补偿 |
| TT04 获准的官方活动可核验后 | 用户在原生福利雷达确认「领取 App 专属券」，成功即绑定知享账号，展示本人余额与到期时间。无留位倒计时，不启动生成。按活动、账号、北京时间活动日和渠道去重，所有原生设备与重装共享 App 资格 | D06、L01 测重复点击、跨设备、并发争最后名额和超时。重复返回原券，结果不明先查原记录，禁止用 `claims`、点击或本机时钟推断成功。已领只终止相应渠道的领取提醒 |
| TT03 联动 Web 与创作端 | 用户选择「去制作」只传公开活动标识。另一产品自行校验会话和授权。同账号换电脑可用，草稿留在原浏览器。Web 和 App 分开领取，顺序不限。Web 可先临时留位，首次受理「领取并生成」才发券，到期未转券的留位可释放 | F04、L01 分别先领 App 和先用 Web，再用已有余额直接生成，不代领另一渠道。链接、日志、分享和回跳不得带身份、凭据、原图、提示词、下载地址或可消费券码。不得用父域 Cookie 共享会话 |
| TT05 合并与交付 | 两端显示同账号当日合并余额，静态与动图分别显示，用户无需选券。同日本人有效底图可跨券使用。预占与交付分开，可下载后才核销 | L01 测跨日、超时、重试、撤销和部分失败。按服务受理日归属，未知先核对，确认失败只补实际预占券的对应类型。不得重复扣减、重复生成或占用次日资格 |

**TT06 失效与降级**。老版本、不支持的活动类型、缺少可信资格或暂停发放时，只提供公开说明和可核实的网页入口。不得把专属操作退化成普通领取外链。区分未知、暂满、暂停和已领完。已有券与新领资格分开显示，名额用完不抹掉可用余额，保留原任务查询、取回与本地作品导出指引。未核实的提醒只能标为日程。账号故障不影响阅读、订阅、搜索、WebDAV、自备模型或本地工坊。第三方源、插件和自建实例不继承任何官方会话，私人阅读数据不进入授权流程。

## 回归与交接

根目录执行以下非打包检查。首轮命令已覆盖仓库结构、样刊和 Schema。与 [Native](../.github/workflows/native.yml) 的 Linux 作业保持一致，两个包分别运行。

```sh
python tools/ci/test_client_config.py
python tools/ci/test_native_links.py
cd packages/tidetrace_runtime
dart format --output=none --set-exit-if-changed lib test
dart analyze --fatal-infos
dart test
cd ../../apps/tidetrace
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
```

缩小故障范围时在 `apps/tidetrace` 执行 `flutter test --no-pub -r expanded` 并追加下表路径。测试文件是回归起点，新增行为先补失败场景。

| 验收编号 | 测试路径与复验内容 |
| --- | --- |
| V01、F01、F04、F05、P01–P04 | `test/reading_service_test.dart test/store_test.dart test/reader_revision_test.dart`，测损坏首页、撤回、迟到详情、事务回滚和旧版福利 |
| D01–D06、N01、U02–U03、F06 | `test/article_feedback_test.dart test/notifications_test.dart test/core`，测同修订暂停、静默、并发去重、撤销、接收方变化和更新目录。事件提醒、简报和消息授权另验，不能只用福利测试签收 |
| R03、S01–S03 | `test/feeds test/sync`，另从真实界面离线修改再同步。当前同步页创建引擎，`_localSnapshot` 比较本机投影。应另核[同步文档](sync.md)要求的业务事务内 `track` 接线，不能只凭引擎单测确认 |
| X01–X04、AI01、AI03–AI04 | `test/sources test/extensions`，测仓库移除与身份冲突、脚本越权、坏包、拒绝扩权、撤回回退和离线编辑 |
| U04–U05、E01、F01 | `test/app_test.dart test/design_test.dart test/visual_qa_test.dart`，另在五端检查五套主题、深浅色、窄宽窗口、放大、读屏、键盘与阅读锚点 |

### 联合首发与回退

1. **跨仓先固定输入**。按[基线 ADR](adr/0001-baseline.md)记录提交、契约版本和[样本摘要](../contracts/v1/SHA256SUMS)。新增可选信息须让旧端忽略，语义、必填字段或权限改变须另立 ADR 并评审版本与兼容窗口。双版本读端先行，重放正例、坏包、撤回和未知类型再切写端。不得让公开读取依赖账号或其他仓库在线。
2. **F02、F03、F06 分开签收**。Native 仅对匹配路径的 PR、主线推送或手动请求构建。默认 `sample`，手动 `configured-lab` 仅注入受限公开配置，仍是测试身份。[制品脚本](../tools/ci/artifacts.py)写入 `device_verified=false`，不能直接进入官网正式目录。Android、iOS、Windows、macOS、Linux 须同提交，按[平台要求](14-platforms.md)逐端核对摘要、签名、公证适用性、真机安装升级、后台、深链、对应源码和 [GPL-3.0-only](../LICENSE) 渠道兼容性。[鸿蒙实验](../.github/workflows/harmony.yml)独立手动运行，未签名样品单列。
3. **L01 复验完整生态**。准备匿名读者和两个合成账号，分别使用普通外链、本机标记和授权活动样例。从同一合成额度变更的分享页分别走浏览器直达和安装后回原资源，核对 ID、修订、到期、关注、事件更正、专栏与撤回。再走工坊自用、独立作者复现、正式市场安装与安全回退。当前市场正式来源仍是示例占位，构建参数校验拒绝示例域，随包测试索引不能替代正式审核。真实入口、恢复、数据授权、任何首发端公开安装或已承诺能力未通过，暂停联合首发。按 TT01–TT06 追加双渠道实测，串用身份、重复发券、错扣或旧页越权均阻断首发。不得自行缩减范围。
4. **故障与恢复**。按[分发恢复](15-distribution.md)停用错误入口，内容用更高批次重新发布合格修订，保留所有已知撤回。问题插件停用。客户端仅在 F05 证明旧程序能安全读取当前库后才退版，否则保留数据并前向修复。修复后重跑受影响用例和 L01。
5. **交接**。按[生产边界 ADR](adr/0002-production-hardening.md)和[组织归属](adr/0003-organization.md)记录任务 ID、改动文件、各仓提交、样本修订、设备与渠道、前置、命令、预期与实际结果、回退证据、阻塞和复验负责人。只用合成标识。并行任务先划分互斥文件。由集成人统一同步看板和[变更记录](../CHANGELOG.md)，检查暂存差异后按约定式中文描述提交。构建、真机验收、公开分发和内容批准各自留证。涉及新身份、对外发布、数据授权或首发范围调整时先取得维护者确认。

跨端需求和验收编号统一对照 [TT01–TT06](17-integration.md)。
