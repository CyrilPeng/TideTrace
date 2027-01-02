# 备份与 WebDAV 同步

对应 [S01–S03 验收](06-delivery.md)、[同步与隐私](11-sync-privacy.md) 和 [本地数据边界](03-architecture.md)。宿主负责选文件、预览界面、授权和刷新本地视图。

## 行为与验收

| 场景 | 操作与可观察结果 |
| --- | --- |
| S01 订阅 | 沿用订阅导入的规范地址和分组。同址只有一条，重复分组去重。私密地址跳过并给出数量，提示在目标设备单独配置。 |
| S02 备份 | 导出、预览、取消时不发网络请求。恢复默认仅新增，替换冲突需明确选择。损坏、版本不兼容、越权字段、伪造 ID、超限输入、预览失效或事务中途失败时原数据完整。恢复后须重新预览远端。 |
| S03 首次连接 | 只读取用户指定的目录。列出本地独有、远端独有、同项冲突与跳过数，确认后才合并。空目录保留本地，读取故障不能当作空目录。 |
| S03 切换目标 | 目录或账号改变后重新预览。本机有效内容可带到新目录，但不能引用旧目标的操作。新目录首次确认、后续编辑和删除均可由另一设备独立读回。 |
| S02/S03 完整性 | 无署名的公开订阅文章与有署名文章使用相同收藏规则；稍后读随备份恢复。导出和上传前检查 10,000 条及 4 MiB 上限，超限时不生成无法恢复的文件，不覆盖远端。 |
| S03 双端 | 两台离线设备分别新增收藏和订阅，按两种顺序连接同一目录并重复同步。两端各一份，只有 WebDAV 请求。 |
| S03 并发 | 两端同时写不同条目时以远端版本为条件提交，抢写后重读合并。并发编辑和删除保留两个版本，读者可恢复编辑或确认删除，处置结果传播到另一端。 |
| S03 恢复 | 模拟断网、回执丢失、重启、上传途中本地再编辑。远端确认保存后才清待发，重试沿用操作标识。旧设备上线遵守删除记录，拒绝远端回退。 |
| S03 退出与隐私 | 退出取消请求，保留本机资料。凭据只在会话内使用，跳转不跟随。未知桶、正文、授权和私密地址不进入文件。遇到已知撤稿保留本地占位，外来数据不能建立官方身份。 |

## 宿主接入

以下是目标接线。当前同步页使用本机快照比较，仍需用真实业务入口验证事务内的逐次变更跟踪。请勿把引擎测试通过记录为宿主端到端通过。

导入 `package:tidetrace/sync/sync.dart`。每个本地库共用一个 `SyncEngine(store, transport)`。业务写入与 `track` 必须共用一个事务。

```dart
final engine = SyncEngine(store, transport);

Future<void> write(List<Mutation> changes) => store.transaction(() async {
  await store.apply(changes);
  await engine.track(changes);
});
```

若直接挂在 `LocalStore.apply`，在事务内完成业务写入后调用一次 `await engine.track(changes)`，外层省去第二次调用。先将可迭代对象转成列表。只传本地用户变更，忽略同步内部桶。引擎按桶和 ID 取批内最后一次修改，忽略相同投影，内部回放有异步上下文保护，避免远端写回再次入队。事务失败时一并回滚。网络操作放在事务外。

| 调用 | 宿主操作 |
| --- | --- |
| `await engine.connect(directory, username: user, password: password)` | 传入 HTTPS 目录 `Uri`，获得 `SyncPreview`。展示目录、`localOnly`、`remoteOnly`、`conflicts` 与 `skipped`。取消时调用 `engine.disconnect()`。 |
| `await engine.confirm(preview)` | 确认当前预览并执行首次合并。预览过期或恢复备份后用 `await engine.preview()` 重新预览再确认。 |
| `await engine.sync()` | 已确认会话的日常同步与断线重试。返回 `SyncReport`，含 `pending`、`conflicts`、`skipped` 与 `lastSuccess`。离线用 `await engine.status()` 查询。 |
| `await engine.resolve(conflict, choice.op)` | 从 `conflict.versions` 选择保留版本。每个选项提供 `title`、`deleted`、`value` 和 `op`。处置与业务更新同事务，随后调用 `sync()` 传播。 |
| `engine.disconnect()` | 同步退出并取消在途传输。用户自行管理远端文件。宿主继续管理共享 `Transport` 的生命周期。 |
| `await engine.backup()` | 保存返回的 `text` 为 UTF-8 JSON，同时显示 `count` 和 `skipped`。文件包含个人数据，明文保存。 |
| `await engine.previewBackup(text)` | 展示 `additions`、`conflicts`、`unchanged` 和 `skipped`。取消时丢弃预览。 |
| `await engine.restore(preview, replaceConflicts: false)` | 返回实际写入数。显式选择 `true` 才替换同项冲突。仅更新允许的字段，其他本机设置保留。 |

合并、处置和恢复成功后由宿主重新加载受影响的业务桶。错误用 `publicError(error)` 展示，避免记录原始文件、地址、认证头和书签。

## 数据范围

目录与用户名共同区分本机操作历史，密码不参与持久化。首次升级时，只有目录和远端操作证据匹配才继承旧会话历史，确认前不迁移。无法确认归属时按独立目标预览，检查本机独有、远端独有和冲突后再确认。若旧版已写入不完整的依赖链，先保留原文件并从已核验的备份恢复，不自动覆盖。

- 同步只处理 `feeds` 和 `saved`。订阅键为 `feed-` 加规范 URL 的 `stableId`，值仅含 `url/title/groups/at`。书签键为 `Story.key`，只传安全元数据。官方及样刊只传引用，显示元数据须取自本机已知内容。写入前复核 `gone/<space>`。
- 本地备份另支持 `later` 和 `settings/reader` 的内置主题偏好。备份不携带同步进度、操作标识或凭据。导入不会写文章库、创建服务连接、开启通知或启用统计。
- 首版仅接受版本 1。WebDAV 目录须已存在，文件名为 `tidetrace-sync.json`。服务需支持强 ETag 与条件 PUT。新建用 `If-None-Match: *`，更新用 `If-Match`。已确认的删除记录持续保留。

在 `apps/tidetrace` 执行 `flutter test --no-pub -r expanded test/sync` 和 `dart analyze lib/sync test/sync`。使用内存数据库、合成数据和模拟 WebDAV。
