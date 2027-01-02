# Source SDK · 第三方扩展源纯逻辑接口

状态：M0 接口与合成验证实现。本文只描述 `apps/tidetrace/lib/sources/source_sdk.dart` 的宿主中立能力，不包含 UI、持久化数据库或官方来源目录。第三方源不是官方内容、样刊或普通订阅。

## 分发与身份边界

- 宿主初始仓库列表为空。正式安装只接受用户已添加仓库中的具体版本；单个定义文件、脚本文本和直链只能交给隔离调试器，不能成为正式安装。
- 仓库与源定义均声明 `kind: "source"` 和 `schema_version: 1`。源声明 `sdk_version`、`min_host_version`、可选 `max_host_version`、版本、作者、能力及逐项域名。
- 安装分为 `prepare...` 与 `confirm...`。新版不兼容、摘要错误、声明式规则静默变为脚本、权限或域名扩大而未获确认时，当前已安装版本保持不变。
- 第三方条目只能通过 `SourceStory.toStory()` 转为宿主 `Story`。其 `space` 固定为 `source-<stableId(repositoryId + ":" + sourceId)>`，定义内容无法指定或覆盖 `space`；因此不能冒充 `official`、`sample`、`feed` 或其他来源。

## 仓库与源定义

仓库索引是 UTF-8 JSON：

```json
{
  "kind": "source",
  "schema_version": 1,
  "repository_id": "example-lab",
  "name": "合成来源实验室",
  "sources": [{
    "id": "synthetic-json",
    "version": "1.0.0",
    "path": "sources/synthetic-json.json",
    "sha256": "<定义 UTF-8 字节的十六进制 SHA-256>"
  }]
}
```

定义示例：

```json
{
  "kind": "source",
  "schema_version": 1,
  "id": "synthetic-json",
  "name": "JSON 合成源",
  "author": "Example Lab",
  "version": "1.0.0",
  "sdk_version": 1,
  "min_host_version": "1.0.0",
  "runtime": "json",
  "domains": ["https://fixtures.example"],
  "capabilities": ["list", "pagination", "detail"],
  "list": {"path": "/page-{page}.json", "items": "items", "next": "next"},
  "detail": {"path": "/detail-{id}.json"},
  "mapping": {
    "id": "id", "title": "title", "url": "url", "summary": "summary",
    "published_at": "published_at"
  }
}
```

`runtime` 只能是 `json` 或 `script`。JSON 路线只包含 URL 模板、受限数据路径和字段映射，不执行表达式。脚本路线在 `list_script` / `detail_script` 中接收 `input.response`、`input.page`、`input.cursor`、`input.id`、`input.story` 等有限 JSON 输入，返回标准化页面或详情；脚本没有网络、文件、凭据、全局对象或其他来源访问口。列表请求 URL 仍由宿主根据声明模板生成。

域名是完整 HTTPS origin，例如 `https://fixtures.example`，不允许路径、查询、账号密码或通配符。每次请求独立核对规范化后的 scheme、host 和有效端口。相对路径只能解析到已逐项授权 origin；重定向由 `Transport` 层拒绝，不能借跳转扩大授权。

## 公开 API

### 模型、限制和错误

- `SourceProblem extends UserProblem`：稳定 `code`、可选 `field` 和可展示消息，不向作者脚本暴露宿主内部错误。
- `SourceLimits`：仓库、定义、响应、页大小、JSON 深度、请求超时、脚本源码/时长/步骤/内存预算；构造时校验范围。
- `SourceVersion`：严格 `major.minor.patch` 比较，不支持浮动分支或版本范围安装。
- `SourceManifest` / `SourceDefinition`：不可变声明、能力、域名、兼容版本、摘要与变更比较。
- `SourcePage` / `SourceStory`：稳定外部 ID、游标、列表及详情；`SourceStory.toStory()` 是唯一身份转换口。
- `SourceCancellation`：可取消单个仓库刷新、安装或读取任务，不影响其他任务。

### 仓库和安装

`SourceRepositoryClient(Transport transport, {SourceLimits limits})`

- `Future<SourceRepository> fetch(Uri index, {SourceCancellation? cancel})`
- `Future<SourceDefinition> definition(SourceRepository repository, String sourceId, String version, {SourceCancellation? cancel})`

`SourceHost({required String hostVersion, int sdkVersion = 1, Json? state})`

- `List<SourceRepository> get repositories`：初始为空。
- `List<InstalledSource> get installed`：初始为空。
- `Future<SourceRepository> addRepository(Uri index, SourceRepositoryClient client, {SourceCancellation? cancel, bool Function(SourceRepository)? acceptsIdentity})`：成功后才加入；同仓库刷新失败保留旧快照。宿主可用可选回调核对本机保留的历史地址摘要，返回 false 时拒绝该索引。请求期间安装或仓库状态已变化则要求重试。这一检查不改变 v1 仓库或 SDK 状态文件。
- `void removeRepository(String repositoryId)`：移除仓库入口及其安装记录，不影响其他仓库；这样持久化状态不会留下失去仓库绑定的来源。
- `Future<SourceInstallPlan> prepareInstall(String repositoryId, String sourceId, String version, SourceRepositoryClient client, {SourceCancellation? cancel})`
- `InstalledSource confirmInstall(SourceInstallPlan plan, {required bool confirmed, Set<String> grantedDomains = const {}, bool allowRuntimeChange = false})`：首次安装确认全部域名，升级只传入新增域名；JSON 路线升级为脚本时还必须显式设置 `allowRuntimeChange: true`。
- `InstalledSource? previousVersion(String repositoryId, String sourceId)`：返回仍兼容、已保留的上一版。
- `String? incompatibility(SourceDefinition definition)`：检查 SDK 与宿主版本区间。
- `Json toJson()`：输出纯 JSON 状态，仓库与当前/上一版定义均保存原始字节的 Base64 和摘要；仓库另存完整索引地址，安装记录另存逐项授权与 `enabled`。
- `SourceHost(..., state: saved)`：严格恢复 `toJson()` 结果。拒绝未知/缺失字段、重复身份、无效 Base64、大小超限、摘要变化、仓库绑定变化、缺失具体版本、越权或缺失授权、不兼容当前/上一版和非法版本方向。恢复失败会抛出 `SourceProblem`，集成方应保留原持久化字节，不用半份状态替换现有快照。

`InstalledSource` 提供当前 `definition`、授权域名、启用状态和上一兼容版本。失败计划不会修改安装表。可停用来源，不影响其他来源或阅读器。

### 隔离读取与调试

脚本源在准备安装时按执行预算独立解析列表和详情脚本，不执行投稿逻辑。语法检查通过不代表接口数据一定符合预期。两条路线的详情均须包含与卡片匹配的 `id` 和 `revision`，例如 `{"id":"tide-1","revision":1,"blocks":[],"references":[]}`；将 ID 换为 `tide-2` 或省略修订应失败。分页时同时递增页码并传回上一页的非空游标，末页返回 null 或省略下一页字段。老安装升级后首次刷新会重建分页状态。

`SourceReader(Transport transport, {String hostVersion = '1.0.0', int sdkVersion = 1, SourceLimits limits = const SourceLimits()})`

- `Future<SourcePage> list(InstalledSource source, {int page = 1, String? cursor, SourceCancellation? cancel})`
- `Future<SourcePage> debugList(SourceDefinition definition, {int page = 1, String? cursor, Set<String> grantedDomains = const {}, SourceCancellation? cancel})`
- `Future<SourceStory> detail(InstalledSource source, SourceStory story, {SourceCancellation? cancel})`
- `Future<SourceStory> debugDetail(SourceDefinition definition, SourceStory story, {Set<String> grantedDomains = const {}, SourceCancellation? cancel})`

`debug...` 只返回内存结果，不写 `SourceHost` 安装表。调用方必须显式传入调试授权，不能继承正式来源权限。分页游标是不透明字符串；由响应声明下一页，不由客户端无限猜测。每次列表和详情都重新检查当前授权及兼容性。

`SourceTask<T>` 包装 `future` 与 `cancel()`，用于宿主同时管理脚本 Isolate 和网络等待。`SourceCancellation` 可在 await 前后及脚本执行期间生效，超时、取消和脚本资源错误统一映射为 `SourceProblem`。

### 自设测试仓库与 CLI

`SourceFixtures` 提供同一合成样刊的两页三条文章、JSON 与脚本定义、仓库索引和预期标准化结果。`SourceRepository.fixture()` 生成可直接用于内存 `Transport` 的测试仓库，不连接真实网站。

`SourceScaffold.json()` 与 `SourceScaffold.script()` 返回项目文件。先在仓库根目录按[开发指南](DEVELOPMENT.md)解析工作区依赖，再执行以下命令。每次初始化指定新目录。用 `--runtime script` 和另一目录复验脚本路线。

```powershell
dart run apps/tidetrace/bin/tidetrace_source.dart init .\my-source --runtime json
dart run apps/tidetrace/bin/tidetrace_source.dart check .\my-source
dart run apps/tidetrace/bin/tidetrace_source.dart run .\my-source
dart run apps/tidetrace/bin/tidetrace_source.dart report .\my-source --host 1.0.0
```

[命令入口](../apps/tidetrace/bin/tidetrace_source.dart)中，`check` 和 `report` 共用兼容性报告，包含宿主版本、能力和拒绝原因。`run` 使用内置合成传输，从第一页开始最多重放两页，并读取首条详情，不支持通过 `--page` 选择页。默认样例应看到两页和一条详情。命令不会安装来源、访问真实内容或要求私有凭据。

## 失败与验收映射

- X01 恶意身份：内容中的 `space`、官方名称、相同文章 ID 不改变来源空间；跨来源键不碰撞。
- X01 详情：JSON 与脚本路线都必须先核对响应的文章 ID、修订与所选卡片，不符时拒绝正文，保留原缓存与索引。
- X01 正式安装：合成双路线首屏两篇，手动加载下一页后共三篇，末页不能继续。翻页失败保留已读页；再次刷新不重复入库。语法无效的脚本更新不得替换可用版本，重启后仍能读取。
- X01 域名与限制：未授权域名在调用 `Transport` 前拒绝；响应、页项数、嵌套、脚本源码、内存和步骤超限只失败当前任务。
- V01/X01 中止：网络等待、脚本死循环等价高步骤负载、显式取消与超时均终止当前任务；其他源可继续读取。
- X01 更新：不支持 SDK/宿主版本、摘要不符、JSON 路线静默改脚本、新增域名未确认时保留旧版；拒绝调试预览成为正式安装。
- X04 自助开发：公开文档、CLI、合成双路线样例、自设测试仓库、错误字段和兼容报告无需官方后台。

验证命令：

```powershell
flutter test --no-pub test/sources
```
