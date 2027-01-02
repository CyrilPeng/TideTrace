# Plugin SDK v1 · 声明式功能插件与工坊

入口 `package:tidetrace/extensions/plugin_sdk.dart`。宿主负责可信资产、用户确认、持久化、系统密钥存储与实际分享。SDK 在内存处理字节、授权、预览和编辑。对照[验收计划](06-delivery.md)、[插件生态](07-plugin-ecosystem.md)、[个人 AI](09-ai.md)和[市场 v1](https://github.com/KnowAndShare-Dev/TideTrace-Plugins/blob/main/docs/format.md)。

## 行为与验收

| 场景 | 操作 | 可观察结果 |
| --- | --- | --- |
| X02 市场 | 选择测试频道，加载完整索引，替换字节或伪造路径 | 只接受固定相对路径、完整清单、原始长度和 SHA-256 均匹配的获准版本。未知能力、跨渠道或损坏时停止安装 |
| X02 更新 | 从只读标题和链接升级为包含署名，拒绝后再同意并回退 | 拒绝后旧版可用，确认仅授予新增权限，回退立即收回多余权限。过期确认不能覆盖新状态 |
| X02 撤回 | 撤回正用版本，断网重开，重放旧索引、换包或遗漏历史 | 立即停用，保留公开原因。仅可回退至更早、兼容且仍获准的版本，重新核验制品与授权。故障期间安全版本仍可使用 |
| X02 故障隔离 | 破坏单个安装项的摘要或制品编码，再次启动 | 单项不可执行，不影响阅读和其他有效安装。不得因隔离损坏记录重置可信索引与撤回历史 |
| X02 默认分享 | 停用、移除、撤回默认分享插件或关闭本地开发模式 | 失效插件不再接收字段，当前会话和重启后均可使用内置标题与链接分享 |
| X02 本地 | 加载同 ID 的目录和 ZIP，关闭开发者模式，再试越界路径、链接、多文件或附加数据 | 本地标明“本地 · 未审核”，身份、更新和授权独立。关闭模式停止本地能力。非法项目在执行前拒绝 |
| X03、AI01 | 离线编辑、撤销、粘贴脚本或低对比主题，修改分享模板，导出再导入 | 无需密钥。错误定位到字段，保留上个有效项目。合成预览只输出样式或文本，缺作者省略单独的署名行 |
| X03、AI03、AI04 | 确认接收方后生成与修订，注入超时、限流、取消、敏感输入及越权输出 | 仅发送创作需求和受限参数上下文，失败后可手改或重试。模型输出和分类均不能自行授权、启用或投稿 |
| X04 | 从插件市场工具创建、校验、预览和打包，再在宿主复验 | 对照具体工具的输出核对兼容性、字段和合成结果。独立 Dart CLI 尚未实现 |

## 客户端对接

```dart
import 'package:tidetrace/extensions/plugin_sdk.dart';

final host = PluginHost(
  platform: 'windows',
  version: '1.0.0',
  testMarket: optedIntoTest,
  developerMode: developerMode,
  state: savedHostJson,
);
host.refresh(indexBytes);
await saveHost(host.toJson());
final entry = host.candidates('demo.byline').first;
final bytes = await readAsset('assets/market/${entry.artifact}');
final plan = host.prepareMarket(entry, bytes);
final consent = await askUser(plan.project.manifest, plan.added, plan.removed);
if (consent != null) {
  host.install(plan, confirmed: true, allow: consent);
  await saveHost(host.toJson());
}
```

- `platform` 取 `android / ios / windows / macos / linux`，`sdk` 默认 1。宿主版本使用三段数字，含下界、排除上界。两个开关默认关闭，`state` 可空。索引与制品传原始 `List<int>`，勿经字符串转码。
- 每次成功 `refresh` **立刻保存** `host.toJson()`。索引读取失败调用 `host.offline()`。恢复后可离线使用已授权的安全版本，再次加载有效索引后才能更换市场版本。把撤回记录与修订作为设备可信状态串行、原子保存，避免旧备份覆盖新记录。
- `host.revision`、`host.available`、`host.entries` 用于列表。`MarketEntry` 有 `manifest / status / reason / artifact / sha256 / size`，撤回版路径为空值。`host.incompatibility(manifest)` 在兼容时返回 null。清单提供 `id / name / author / kind / description / version / license / platforms / permissions / changes / minHostVersion / maxHostVersion / sdkVersion`。分享入口只用插件 ID 定位已有记录。
- `candidates(id)` 按数字版本降序列出安装或升级目标，空列表时禁用按钮。回退时给 `candidates` 和 `prepareMarket` 都传 `rollback: true`。可核对 `plan.project.bytes` 源码及 `plan.project.digest`。取消即丢弃计划。`allow` 仅传用户勾选的新增权限，空集合也需确认操作。
- `host.installed` 中的 `InstalledPlugin` 提供 `key / local / manifest / project / enabled / reason / grants`。`key` 区分 `test:ID` 与 `local:ID`。调用 `host.disable(key)` 撤销全部授权、`host.prepareEnable(key)` 重新申请或 `host.remove(key)` 移除。开关、安装、停用、移除后同步保存。捕获 `PluginProblem` 并显示 `code / field / message`。
- 用户主动分享时调用 `host.share(key, title: title, url: url, author: author)`，按 `grants` 提供字段。返回纯文本。主题用 `host.theme(key)` 的 Json，宿主按实际亮暗色核对可读性。撤回后重新查状态，清除旧覆盖值。

## 本地开发与工坊

```dart
final workshop = PluginWorkshop(PluginProject.create('theme'));
workshop.editTheme({'fontSize': 19, 'lineHeight': 1.7}, radius: 12);
final overrides = workshop.overrides;
final prompt = workshop.externalPrompt('改用深色背景');
workshop.pasteTheme('{"seed":"#885032","text":"#392B24","background":"#FFF5E5"}');
workshop.undo();
final saved = workshop.toJson();
final restored = PluginWorkshop.fromJson(saved);

final share = PluginWorkshop(PluginProject.create('share'));
share.editShare('《{title}》\n作者：{author}\n{url}');
final samples = share.current.sampleShares();
final zip = share.current.toZip();
final plan = host.prepareLocal(PluginProject.fromZip(zip));
```

`PluginProject.parse(bytes)` 检查单份 UTF-8 制品，`PluginProject.fromJson(json)` 构造本地项目，`await host.loadLocal(path)` 从目录或文件返回计划，`host.importZip(bytes)` 接收用户选中的 ZIP 字节。加载入口由开发者模式控制，工坊编辑和合成预览可独立运行。确认本地计划与市场安装共用 `host.install`。

- 粘贴只接受单个参数对象。必填 `seed`，可选 `background / text / fontSize / lineHeight`。颜色为 #RRGGBB，字号 12–32，行距 1.2–2.4，正文对比度至少 4.5:1。圆角 `radius` 为本机外观设置，范围 0–48，随工坊历史保存。v1 制品、粘贴和模型输出使用市场规定的五个字段。
- 分享模板使用纯文本与 `{title}`、`{url}` 和可选的 `{author}`。编辑自动推导最小声明权限。`workshop.changes.fields / added / removed` 比较最近修订，`canUndo / canRedo` 控制历史操作。`current` 为最近可预览的项目。

## 个人模型

```dart
final model = WorkshopModel(baseUrl: 'http://127.0.0.1:11434/v1', model: modelName);
await model.checkConnection(transport, confirmed: userConfirmed, apiKey: key);
await workshop.generate(transport, model, instruction,
    confirmed: userConfirmed, apiKey: key);
```

每次请求前展示接收方 `model.endpoint`、模型、操作与费用提示，获取当次同意。远程使用 HTTPS 和自备密钥，环回模型可使用 HTTP 和空密钥。只传用户主动输入的创作需求。连接检查读取模型列表，生成走 OpenAI 兼容聊天补全。密钥由宿主按接收方从安全存储读取，单次传入。设置与福利雷达之间只保留非敏感地址与模型名，福利页分别展示网页赠额与 API 资格。取消、关闭个人 AI 或切换接收方时调用 `workshop.cancel()`。失败后显示字段提示，允许手改或重试。

## CLI 与兼容性

当前主仓只提供[源 CLI](../apps/tidetrace/bin/tidetrace_source.dart)。插件作者请在 [TideTrace-Plugins](https://github.com/KnowAndShare-Dev/TideTrace-Plugins) 仓库根目录使用 Python 3.11 以上版本。以下仅操作自建合成项目，输出路径须未使用。

```powershell
python -m market create share build/note --id workshop.note --name 摘记 --author 示例作者 --license MIT
python -m market check build/note --host 1.0.0 --platform linux --sdk 1
python -m market preview build/note --test-only --allow article.title --allow article.url
python -m market pack build/note --out build/note.zip
python -m market unpack build/note.zip --out build/copy.json
python -m market diff build/copy.json build/note
```

主题、版本变化和投稿流程见[作者演练](https://github.com/KnowAndShare-Dev/TideTrace-Plugins/blob/main/docs/development.md)。客户端依赖就绪后，在本仓 `apps/tidetrace` 下运行 `flutter test --no-pub test/extensions` 复核宿主行为。独立 Dart 插件命令行工具仍为开发目标。

目录限单个普通文件 `plugin.json`，ZIP 采用市场 v1 固定元信息的单文件存储格式。投稿由作者另行决定，准备源码、许可依据、版本、摘要、平台、权限差异与合成预览报告。更改获准制品须升版本。未知 SDK、字段或主版本停止加载，保留上次可用记录。迁移先更新消费者并重放正反例，再切换生产者。
