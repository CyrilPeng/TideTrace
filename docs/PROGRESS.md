# TideTrace · 开发进度

[协作规范](../AGENTS.md) · [路线图](06-delivery.md) · [ADR 0001](adr/0001-baseline.md)

## 当前交接

- 当前：M0–M5 可运行原型联合验收已通过，共用公开读取契约 1.0.0；首次公开发布仍须通过 L01。
- 负责人：本仓集成人。写入范围：Flutter 客户端、公开读取契约和开发者 SDK。跨仓以 [v1 合成样刊](../contracts/v1/README.md) 与校验清单为准。
- 下一步：安排移动端与桌面端真机、签名、正式域名、生产部署和恢复验收；原型通过不等于正式首发。
- 验证入口：`python tools/check_repo.py`；[持续检查](../.github/workflows/quality.yml)。检查通过不等于完成产品验收。

## 本地候选验证

- `flutter analyze --no-pub --fatal-infos`：0 个问题；`flutter test --no-pub`：115 项通过。
- 受限运行时：`dart analyze` 无问题，`dart test`：23 项通过，覆盖越权、资源超限、取消和隔离。
- `python contracts/verify.py`：14 条合成内容通过；`python tools/verify_schema.py`：公开 Schema 通过。
- `dart format --output=none --set-exit-if-changed ...`：85 个 Dart 文件无格式变化；`python tools/check_repo.py` 通过。
- 本地测试使用内存数据库和合成传输，未构建或发布公开安装包。Drift 在同步测试中打印多实例诊断警告，但 115 项测试均通过。

## 原型联合验收

- 最终 Native 输入提交 `139557f` 的 [Native 工作流](https://github.com/CyrilPeng/TideTrace/actions/runs/53147777457) 五端全部通过；制品 manifest 均绑定对应完整提交，未签名与调试属性没有被描述为正式发布。
- Windows x64 CI 制品已在本机核对 SHA256 并真实启动：进程持续响应，离线窗口标题为 `TideTrace`，检查时 TCP 连接为 0；[鸿蒙实验工作流](https://github.com/CyrilPeng/TideTrace/actions/runs/53147799777) 已生成未签名样品 HAP。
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
