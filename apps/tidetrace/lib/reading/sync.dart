import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../core/reader.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import '../sync/sync.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  late final SyncEngine _engine;
  final _directory = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  SyncPreview? _preview;
  SyncReport? _report;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final model = ref.read(readerProvider);
    _engine = SyncEngine(model.store, model.transport);
  }

  @override
  void dispose() {
    _engine.disconnect();
    _directory.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) flash(context, publicError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Screen(
      title: '备份与 WebDAV',
      width: 860,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HintBox(
            '同步只包含订阅与收藏，使用你自己的 WebDAV 目录。账号密码仅在当前会话内使用，不进入备份、日志或统计。',
            title: '不需要潮迹账号',
          ),
          const Section('本地备份', caption: '另含稍后读与内置主题偏好；凭据和同步进度不会写入文件。'),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _export,
                icon: const Icon(Icons.download_outlined),
                label: const Text('导出备份'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('预览并恢复'),
              ),
            ],
          ),
          const Section('连接自己的 WebDAV'),
          TextField(
            controller: _directory,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '已存在的 HTTPS 目录',
              hintText: 'https://dav.example.com/tidetrace',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _username,
            decoration: const InputDecoration(labelText: '用户名（可选）'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '密码 / 应用令牌（可选）'),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: const Icon(Icons.preview_outlined),
                label: const Text('读取并预览'),
              ),
              if (_preview != null)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _confirm,
                  icon: const Icon(Icons.merge),
                  label: const Text('确认首次合并'),
                ),
              if (_report != null)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _sync,
                  icon: const Icon(Icons.sync),
                  label: const Text('立即同步'),
                ),
            ],
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
          if (_preview != null) ...[
            const Section('首次合并预览', caption: '远端读取失败不会被当成空目录；取消不会写入。'),
            Surface(
              padding: const EdgeInsets.all(16),
              child: Text(
                '仅本机：${_preview!.localOnly.length}\n仅远端：${_preview!.remoteOnly.length}\n同项冲突：${_preview!.conflicts.length}\n跳过敏感或无效记录：${_preview!.skipped}',
              ),
            ),
          ],
          if (report != null) ...[
            const Section('同步状态'),
            Surface(
              padding: const EdgeInsets.all(16),
              child: Text(
                '待发操作：${report.pending}\n待处理冲突：${report.conflicts.length}\n跳过：${report.skipped}\n上次成功：${localTime(report.lastSuccess)}',
              ),
            ),
            for (final conflict in report.conflicts)
              _Conflict(
                conflict: conflict,
                resolve: (choice) => _run(() async {
                  await _engine.resolve(conflict, choice.op);
                  _report = await _engine.sync();
                  await ref.read(readerProvider).reload();
                  if (mounted) setState(() {});
                }),
              ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: () {
                _engine.disconnect();
                setState(() {
                  _report = null;
                  _preview = null;
                });
              },
              icon: const Icon(Icons.link_off),
              label: const Text('断开此会话，保留本机数据'),
            ),
          ],
          const Section('冲突与故障'),
          const Text(
            '不同条目的修改会并存。同一项并发编辑与删除会保留可选版本。网络失败保留本机修改，远端确认后才清待发；旧设备不能把已删除条目带回来。',
          ),
        ],
      ),
    );
  }

  Future<void> _connect() => _run(() async {
    final preview = await _engine.connect(
      Uri.parse(_directory.text.trim()),
      username: _username.text,
      password: _password.text,
    );
    if (mounted) setState(() => _preview = preview);
  });

  Future<void> _confirm() => _run(() async {
    final preview = _preview;
    if (preview == null) return;
    _report = await _engine.confirm(preview);
    _preview = null;
    await ref.read(readerProvider).reload();
    if (mounted) setState(() {});
  });

  Future<void> _sync() => _run(() async {
    _report = await _engine.sync();
    await ref.read(readerProvider).reload();
    if (mounted) setState(() {});
  });

  Future<void> _export() => _run(() async {
    final backup = await _engine.backup();
    final location = await getSaveLocation(
      suggestedName: 'tidetrace-backup.json',
      acceptedTypeGroups: const [
        XTypeGroup(label: '潮迹备份', extensions: ['json']),
      ],
    );
    if (!mounted) return;
    if (location == null) {
      await SharePlus.instance.share(
        ShareParams(text: backup.text, subject: '潮迹本地备份'),
      );
    } else {
      await File(location.path).writeAsString(backup.text);
      if (mounted) {
        flash(context, '备份已导出：${backup.count} 条，跳过 ${backup.skipped} 条敏感或无效记录');
      }
    }
  });

  Future<void> _import() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '潮迹备份', extensions: ['json']),
      ],
    );
    if (file == null) return;
    final preview = await _engine.previewBackup(await file.readAsString());
    if (!mounted) return;
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复预览'),
        content: Text(
          '新增：${preview.additions}\n同项冲突：${preview.conflicts}\n无变化：${preview.unchanged}\n跳过：${preview.skipped}\n\n默认仅新增。是否用备份覆盖同项冲突？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('仅新增'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('覆盖冲突'),
          ),
        ],
      ),
    );
    if (replace == null || !mounted) return;
    final count = await _engine.restore(preview, replaceConflicts: replace);
    await ref.read(readerProvider).reload();
    if (mounted) flash(context, '已恢复 $count 条记录，本机其他设置保持不变');
  });
}

class _Conflict extends StatelessWidget {
  const _Conflict({required this.conflict, required this.resolve});
  final SyncConflict conflict;
  final ValueChanged<SyncVersion> resolve;

  @override
  Widget build(BuildContext context) => Surface(
    border: true,
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '同项冲突 · ${conflict.id}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        for (final choice in conflict.versions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              choice.deleted ? Icons.delete_outline : Icons.edit_outlined,
            ),
            title: Text(choice.title),
            subtitle: Text(choice.deleted ? '删除版本' : '保留编辑版本'),
            trailing: TextButton(
              onPressed: () => resolve(choice),
              child: const Text('选择'),
            ),
          ),
      ],
    ),
  );
}
