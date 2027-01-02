# 潮迹 · TideTrace

**看见热点，读懂脉络。**

潮迹是面向普通互联网用户的跨平台资讯阅读器。打开首页看精选，沿事件时间线补齐前情，在福利雷达核对实际可领的资源。切到订阅，只读自己选择的来源。

**让信息自由流动，让声音被听见。**

[知享造物局](https://github.com/KnowAndShare-Dev)出品 · 独立开发者 [CyrilPeng](https://github.com/CyrilPeng)

[开发指南](docs/DEVELOPMENT.md) · [当前进度](docs/PROGRESS.md) · [ADR 0004](docs/adr/0004-optional-benefits.md) · [专栏与自营活动的跨端约定](docs/17-integration.md)

## 当前进度

当前已有可运行的 Flutter 合成样刊候选工程、受限脚本运行时、Source SDK、Plugin SDK 和五端构建工作流。默认样刊完全离线，不等同于正式内容服务、公开安装包或生产验收。本仓库是潮迹客户端、公开读取协议与开发者文档的主仓库。

本轮新增福利系统提醒与后台补查、网页及通知深链、主动检查更新、接收方绑定的匿名统计、独立生产插件频道和可复现的 LAB 配置注入。官网另提供脱敏更新目录与手动生产候选工作流；这些增量仍使用合成数据验收，正式域名、签名、真机后台、生产审批和部署均未完成。

已确认第 01–12 项、四仓库分工、[公开域名体系](docs/15-distribution.md)和[客户端分发策略](docs/14-platforms.md)。主域名将另行购买，文档中的 `tidetrace.example` 仅作示例。

**第 14.1 项已确认：[v1.0 完整生态首发](docs/01-product.md)。** 福利雷达 Web 与五端 App 一同推广。首版包含事件阅读与提醒、开放订阅与 WebDAV、自建接入、双路线扩展源、开发者工具、官方插件市场和 AI 插件开发助手。首发前分阶段验证，不提前发布精简版。

**第 14.2 项已确认：[架构先行、分阶段并行](docs/06-delivery.md)。** M0–M5 合成原型联合验收已通过，本轮生产闭环增量已完成本地候选验证。五端与鸿蒙构建以 GitHub Actions 的实际记录为准，真机、签名、正式域名和公开发布尚未完成。

## 工程入口

- `apps/tidetrace`：Flutter 客户端。包含官方频道、事件阅读、福利关注、RSS/Atom/OPML、本地检索、WebDAV 与备份、五套主题、第三方源、插件市场及 AI 工坊。
- `packages/tidetrace_runtime`：具备语法白名单、资源预算、超时和单任务取消的受限 JavaScript 子集。
- `contracts/v1`：跨仓共享的合成样刊、Schema、正常与异常重放材料。
- [客户端验证](docs/client.md)、[Source SDK](docs/source-sdk.md)、[Plugin SDK](docs/plugin-sdk.md)、[同步与备份](docs/sync.md)和[持续构建](docs/ci.md)。

本地验证不重打包：根目录执行 `flutter pub get --enforce-lockfile`，再按[客户端验证](docs/client.md)运行分析、测试和仓库检查。公开安装制品只由 [Native 工作流](.github/workflows/native.yml)从提交构建；鸿蒙样例使用独立的 [Harmony 工作流](.github/workflows/harmony.yml)。

**读者从官网开始**：计划由官网提供试读、下载、安装帮助和版本更新，应用商店逐步接入。**开发者从 GitHub 开始**：在此参与开源协作、查阅[公开协议](docs/04-protocol.md)和[第三方源开发规划](docs/07-plugin-ecosystem.md)。官方不分发第三方源。

## 三条阅读路径

- **福利雷达** 先看免费额度、限制、截止和核实依据，再决定是否申请。在 App 中可以关注变化。[资源目录与监控](docs/10-benefits.md)
- **事件阅读器** 首次阅读能查到起因、转折和出处，再次访问时突出新增与更正。[阅读与事件](docs/08-reading.md)
- **潮迹工坊** 用一句话，创造属于你的阅读体验。用个人模型生成主题，也能使用模板和离线编辑器。[AI 接入](docs/09-ai.md)

[打开五套主题对照样刊](docs/theme-review.html) · 下载后用浏览器打开，使用虚构内容，无需联网。客户端默认 Material Design 3，可切换 Apple 风格、极简阅读、数字杂志与信息工具。

## 项目分工

| 仓库 | 范围 |
| --- | --- |
| [TideTrace](https://github.com/KnowAndShare-Dev/TideTrace) | 主仓库。Flutter 客户端、公开协议、SDK 设计与跨仓验收 |
| [TideTrace-Web](https://github.com/KnowAndShare-Dev/TideTrace-Web) | 公开官网与福利雷达，按浏览器习惯独立设计响应式布局 |
| [TideTrace-Plugins](https://github.com/KnowAndShare-Dev/TideTrace-Plugins) | 官方插件市场的注册、审核与版本索引，不收录第三方内容源 |

官方内容生产服务与编辑工作台独立私有运营。公开读取协议支持第三方自建兼容服务。第三方扩展源由用户自行添加的源仓库分发。

## 阅读地图

| 设计文档 | 关注的问题 |
| --- | --- |
| [01 产品定义与需求](docs/01-product.md) | 用户任务、已确认决策和需求编号 |
| [02 信息架构与交互](docs/02-experience.md) | 手机与桌面导航、状态和异常恢复 |
| [03 客户端架构与数据](docs/03-architecture.md) | 模块分工、数据隔离与持久化 |
| [04 公开协议与来源契约](docs/04-protocol.md) | JSON 示例、兼容性、撤回与自建服务 |
| [05 公开内容与署名](docs/05-editorial.md) | 官方频道的权力、约束、纠错和出处 |
| [06 路线图与验收](docs/06-delivery.md) | 里程碑、验收用例与发布条件 |
| [07 插件与开发者体验](docs/07-plugin-ecosystem.md) | 来源、功能插件、开发模式与工坊 |
| [08 分层阅读与事件](docs/08-reading.md) | 原文、摘要、时间线、离线保存与版权 |
| [09 个人 AI 接入](docs/09-ai.md) | 自选模型、离线替代与数据授权 |
| [10 福利雷达](docs/10-benefits.md) | 资源条件、核实状态和历史变化 |
| [11 同步与隐私](docs/11-sync-privacy.md) | WebDAV、冲突处理与统计授权 |
| [12 读者权益](docs/12-reader-rights.md) | 利益披露、费用提示与选择权 |
| [13 设计语言与主题](docs/13-design.md) | 五套内置风格与跨端品牌 |
| [14 原生平台与构建](docs/14-platforms.md) | 五端首发、鸿蒙实验适配和 GitHub Actions |
| [15 公开分发与恢复](docs/15-distribution.md) | 域名与路径、静态快照、缓存一致性与失效处理 |
| [16 官网与福利雷达 Web](docs/16-web.md) | 浏览器内的阅读、筛选与分享 |

## 开源与内容权利

客户端选定 [GNU GPL 第 3 版](https://www.gnu.org/licenses/gpl-3.0.html)（`GPL-3.0-only`）。分发受该许可约束的衍生客户端需遵守其条款并提供对应源码。第三方可独立实现公开协议。品牌、报道、配图及第三方内容仍受各自授权约束。各仓库的许可范围以对应仓库说明为准。

[开发进度](docs/PROGRESS.md) · [协作约定](AGENTS.md) · [架构决策](docs/adr/0001-baseline.md) · [变更记录](CHANGELOG.md)
