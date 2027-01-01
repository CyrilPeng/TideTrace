# TideTrace · 开发进度

[协作规范](../AGENTS.md) · [路线图](06-delivery.md) · [ADR 0001](adr/0001-baseline.md)

## 当前交接

- 当前：M0–M4 已形成可运行的本地候选，共用公开读取契约 1.0.0；M5 联合验收进行中，首次公开发布仍须通过 L01。
- 负责人：本仓集成人。写入范围：Flutter 客户端、公开读取契约和开发者 SDK。跨仓以 [v1 合成样刊](../contracts/v1/README.md) 与校验清单为准。
- 下一步：从候选提交取得五端 CI 与鸿蒙实验结果，联合 Web、Server、Plugins 复验；再分别安排真机、签名、正式域名和生产恢复验收。
- 验证入口：`python tools/check_repo.py`；[持续检查](../.github/workflows/quality.yml)。检查通过不等于完成产品验收。

## 本地候选验证

- `flutter analyze --no-pub`：0 个问题；`flutter test --no-pub`：108 项通过。
- 受限运行时：`dart analyze` 无问题，`dart test`：23 项通过，覆盖越权、资源超限、取消和隔离。
- `python contracts/verify.py`：14 条合成内容通过；`python tools/verify_schema.py`：公开 Schema 通过。
- `dart format --output=none --set-exit-if-changed ...`：85 个 Dart 文件无格式变化；`python tools/check_repo.py` 通过。
- 本地测试使用内存数据库和合成传输，未构建或发布公开安装包。Drift 在同步测试中打印多实例诊断警告，但 108 项测试均通过。

## 阶段记录

| 阶段 | 状态 | 证据与待办 |
| --- | --- | --- |
| M0 技术验证 | 本地通过，CI 待核验 | 契约、持久化、五主题、双路线运行时与插件宿主已重放；五端和鸿蒙以 Actions 记录为准 |
| M1 基础架构 | 本地通过 | Flutter 工程、Drift、Dio、Riverpod、路由与五主题共用状态；108 项客户端测试通过 |
| M2 核心业务 | 合成场景通过 | 官方频道、阅读、福利、事件、更正与撤回使用同一批样刊；真实出版由服务端联合验证 |
| M3 完整阅读体验 | 合成场景通过 | RSS/Atom/OPML、搜索、收藏、WebDAV 双端合并、备份恢复及官方关闭后的隐私启动已覆盖 |
| M4 完整扩展生态 | 本地联调通过 | Source/Plugin SDK、仓库与本地分发边界、市场生命周期、AI 工坊和受限脚本均有测试 |
| M5 联合验收 | 进行中 | 待五端 CI、浏览器联调、候选制品核对；真机、正式域名与公开发布不得由本地测试代替 |

更新阶段时写明已交付行为、可重复的命令或运行记录、失败与下一步。不得用“完成开发”代替真机验证、生产验收或正式发布。
