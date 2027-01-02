import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../core/analytics.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/widgets.dart';
import '../extensions/extension_controller.dart';
import '../extensions/plugin_sdk.dart';
import 'ai_settings.dart';

class WorkshopScreen extends ConsumerStatefulWidget {
  const WorkshopScreen({super.key});

  @override
  ConsumerState<WorkshopScreen> createState() => _WorkshopScreenState();
}

class _WorkshopScreenState extends ConsumerState<WorkshopScreen> {
  PluginWorkshop? _workshop;
  String _kind = 'theme';
  final _instruction = TextEditingController();
  final _template = TextEditingController();
  final _seed = TextEditingController();
  final _background = TextEditingController();
  final _text = TextEditingController();
  final _storage = const FlutterSecureStorage();

  @override
  void initState() {
    super.initState();
    _load('theme');
  }

  Future<void> _load(String kind) async {
    final data = await ref.read(readerProvider).store.get('workshop', kind);
    final project = data == null
        ? PluginProject.create(
            kind,
            id: 'workshop.my-$kind',
            name: kind == 'theme' ? '我的阅读主题' : '我的分享摘记',
            author: '本地创作者',
          )
        : null;
    if (!mounted) return;
    setState(() {
      _kind = kind;
      _workshop = data == null
          ? PluginWorkshop(project!)
          : PluginWorkshop.fromJson(data);
      _syncFields();
    });
  }

  void _syncFields() {
    final workshop = _workshop;
    if (workshop == null) return;
    _seed.text = workshop.current.theme?.str('seed') ?? '';
    _background.text = workshop.current.theme?.str('background') ?? '';
    _text.text = workshop.current.theme?.str('text') ?? '';
    _template.text = workshop.current.template ?? '';
  }

  Future<void> _save() async {
    final workshop = _workshop;
    if (workshop != null) {
      final reader = ref.read(readerProvider);
      await reader.store.put('workshop', _kind, workshop.toJson());
      if (_kind == 'theme') {
        await AnalyticsService(
          reader.store,
          reader.transport,
          endpoint: reader.config.feedback,
        ).record('theme_save');
      }
    }
  }

  Future<void> _change(VoidCallback action) async {
    try {
      action();
      await _save();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) flash(context, publicError(error));
    }
  }

  @override
  void dispose() {
    _workshop?.cancel();
    _instruction.dispose();
    _template.dispose();
    _seed.dispose();
    _background.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final workshop = _workshop;
    if (workshop == null) {
      return const Screen(
        title: '潮迹工坊',
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final theme = workshop.current.theme;
    final paper =
        hexColor(theme?.str('background') ?? '') ?? const Color(0xffffffff);
    final ink = hexColor(theme?.str('text') ?? '') ?? const Color(0xff202124);
    final seed = hexColor(theme?.str('seed') ?? '') ?? context.colors.primary;
    final fontSize = theme?.decimal('fontSize', 18) ?? 18.0;
    final lineHeight = theme?.decimal('lineHeight', 1.8) ?? 1.8;
    return Screen(
      title: '潮迹工坊',
      width: 1000,
      actions: [
        IconButton(
          onPressed: workshop.canUndo ? () => _change(workshop.undo) : null,
          icon: const Icon(Icons.undo),
          tooltip: '撤销',
        ),
        IconButton(
          onPressed: workshop.canRedo ? () => _change(workshop.redo) : null,
          icon: const Icon(Icons.redo),
          tooltip: '重做',
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('用一句话，创造属于你的阅读体验。', style: context.design.headline(25)),
          const SizedBox(height: 8),
          const Text('从模板开始，离线也能完成。AI 只负责生成候选参数，不会自动启用、导出或投稿。'),
          const SizedBox(height: 16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'theme',
                icon: Icon(Icons.palette_outlined),
                label: Text('阅读主题'),
              ),
              ButtonSegment(
                value: 'share',
                icon: Icon(Icons.share_outlined),
                label: Text('分享工具'),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => _load(value.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _instruction,
            minLines: 2,
            maxLines: 4,
            maxLength: 4000,
            decoration: InputDecoration(
              labelText: '创作需求',
              hintText: _kind == 'theme'
                  ? '例如：暖纸底色、深棕正文，适合睡前长文阅读'
                  : '例如：标题加作者，换行后附上原文链接',
              suffixIcon: IconButton(
                onPressed: _generate,
                icon: const Icon(Icons.auto_awesome),
                tooltip: '使用个人 AI 生成',
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => context.push('/ai-settings'),
                icon: const Icon(Icons.api),
                label: const Text('接入个人 AI'),
              ),
              TextButton.icon(
                onPressed: _externalPrompt,
                icon: const Icon(Icons.copy),
                label: const Text('复制外部 AI 提示词'),
              ),
              if (_kind == 'theme')
                TextButton.icon(
                  onPressed: _paste,
                  icon: const Icon(Icons.paste),
                  label: const Text('粘贴主题参数'),
                ),
            ],
          ),
          const Divider(height: 32),
          if (_kind == 'theme') ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _seed,
                    decoration: const InputDecoration(labelText: '强调色 #RRGGBB'),
                    onSubmitted: (_) => _applyColors(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _background,
                    decoration: const InputDecoration(labelText: '正文背景'),
                    onSubmitted: (_) => _applyColors(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _text,
                    decoration: const InputDecoration(labelText: '正文颜色'),
                    onSubmitted: (_) => _applyColors(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _applyColors,
                child: const Text('应用颜色并校验对比度'),
              ),
            ),
            Text('字号 ${fontSize.round()}'),
            Slider(
              value: fontSize,
              min: 12,
              max: 32,
              divisions: 20,
              onChanged: (value) => _change(
                () => workshop.editTheme({'fontSize': value.round()}),
              ),
            ),
            Text('行距 ${lineHeight.toStringAsFixed(2)}'),
            Slider(
              value: lineHeight,
              min: 1.2,
              max: 2.4,
              divisions: 12,
              onChanged: (value) =>
                  _change(() => workshop.editTheme({'lineHeight': value})),
            ),
            Text('圆角 ${workshop.radius.round()}'),
            Slider(
              value: workshop.radius.toDouble(),
              min: 0,
              max: 48,
              divisions: 12,
              onChanged: (value) => _change(
                () => workshop.editTheme(const {}, radius: value.round()),
              ),
            ),
          ] else ...[
            TextField(
              controller: _template,
              minLines: 5,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: '纯文本分享模板',
                helperText: '必须包含 {title} 与 {url}，可选 {author}。不支持脚本或其他表达式。',
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: () =>
                    _change(() => workshop.editShare(_template.text)),
                child: const Text('预览并更新权限'),
              ),
            ),
          ],
          const Section('合成预览', caption: '不使用你的私人文章，不执行任何来源脚本。'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: paper,
              borderRadius: BorderRadius.circular(workshop.radius.toDouble()),
              border: Border.all(color: context.colors.outlineVariant),
            ),
            child: _kind == 'theme'
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '潮迹 · 事件阅读',
                        style: TextStyle(
                          color: seed,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '看见热点，读懂脉络',
                        style: TextStyle(
                          color: ink,
                          fontSize: fontSize + 5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '一条新闻不只是标题。沿着前情、证据与更正，把真正重要的变化读明白。',
                        style: TextStyle(
                          color: ink,
                          fontSize: fontSize,
                          height: lineHeight,
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final sample in workshop.current.sampleShares())
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(
                            sample,
                            style: TextStyle(
                              color: ink,
                              fontSize: 16,
                              height: 1.7,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (workshop.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: HintBox(
                workshop.lastError!.message,
                title:
                    '${workshop.lastError!.code} · ${workshop.lastError!.field}',
                warning: true,
              ),
            ),
          const Section('保存与下一步', caption: '生成、启用、导出和投稿始终是独立操作。'),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: _selfUse,
                icon: const Icon(Icons.install_mobile),
                label: const Text('保存为本地插件'),
              ),
              OutlinedButton.icon(
                onPressed: _export,
                icon: const Icon(Icons.ios_share),
                label: const Text('导出项目'),
              ),
              TextButton.icon(
                onPressed: () => openWebsite(
                  context,
                  'https://github.com/KnowAndShare-Dev/TideTrace-Plugins',
                ),
                icon: const Icon(Icons.upload_outlined),
                label: const Text('查看投稿要求'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _applyColors() => _change(
    () => _workshop!.editTheme({
      'seed': _seed.text.trim(),
      if (_background.text.trim().isNotEmpty)
        'background': _background.text.trim(),
      if (_text.text.trim().isNotEmpty) 'text': _text.text.trim(),
    }),
  );

  Future<void> _generate() async {
    final reader = ref.read(readerProvider);
    try {
      final model = WorkshopModel(
        baseUrl: reader.settings.str('aiEndpoint'),
        model: reader.settings.str('aiModel'),
      );
      final request = _instruction.text.trim();
      if (request.isEmpty) throw const UserProblem('先写下一句创作需求');
      if (!await confirm(
        context,
        title: '让个人 AI 生成候选参数？',
        body:
            '接收方：${model.endpoint}\n模型：${model.model}\n发送：这条创作需求与当前受限参数\n不包含文章、订阅或收藏。可能产生服务商费用。生成后只更新预览。',
        accept: '确认并生成',
      )) {
        return;
      }
      final key = await _storage.read(
        key: aiKeyName(model.endpoint, model.model),
      );
      if (!mounted) return;
      await perform(context, () async {
        await _workshop!.generate(
          reader.transport,
          model,
          request,
          confirmed: true,
          apiKey: key,
        );
        await _save();
        if (mounted) setState(_syncFields);
      }, success: '候选参数已生成，请检查预览后再决定是否启用');
    } catch (error) {
      if (mounted) flash(context, publicError(error));
    }
  }

  Future<void> _externalPrompt() async {
    if (_instruction.text.trim().isEmpty) {
      flash(context, '先写下一句创作需求');
      return;
    }
    await perform(context, () async {
      final prompt = _workshop!.externalPrompt(_instruction.text);
      await SharePlus.instance.share(
        ShareParams(text: prompt, subject: '潮迹工坊外部 AI 提示词'),
      );
    });
  }

  Future<void> _paste() async {
    final controller = TextEditingController();
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('粘贴受限主题参数'),
            content: TextField(
              controller: controller,
              maxLines: 8,
              decoration: const InputDecoration(
                hintText:
                    '{"seed":"#006D67","background":"#FFFFFF","text":"#202124"}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('校验并预览'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted) await _change(() => _workshop!.pasteTheme(controller.text));
    controller.dispose();
  }

  Future<void> _selfUse() async {
    final extensions = ref.read(extensionProvider);
    if (!extensions.developerMode) {
      if (!await confirm(
        context,
        title: '开启开发者模式？',
        body: '本地作品会标记为“未审核”，不与市场授权混用。此操作不会投稿或上传。',
        accept: '开启并继续',
      )) {
        return;
      }
      await extensions.setDeveloperMode(true);
    }
    if (!mounted) return;
    await perform(context, () async {
      final plan = extensions.host.prepareLocal(_workshop!.current);
      final allowed = plan.added.toSet();
      if (!await confirm(
        context,
        title: '保存本地插件？',
        body:
            '${plan.project.manifest.name} · ${plan.project.manifest.version}\n新增权限：${plan.added.isEmpty ? '无' : plan.added.join('、')}\n收回权限：${plan.removed.isEmpty ? '无' : plan.removed.join('、')}\n\n保存后仍需你主动应用。',
        accept: '确认保存',
      )) {
        return;
      }
      await extensions.install(plan, allowed);
      if (_kind == 'theme') {
        await extensions.selectTheme(
          'test:${plan.project.manifest.id}' == plan.key ? plan.key : plan.key,
        );
      } else {
        await extensions.selectShare(plan.key);
      }
    }, success: '已保存并应用本地作品，可在功能插件中撤销');
  }

  Future<void> _export() async {
    final workshop = _workshop!;
    final location = await getSaveLocation(
      suggestedName: 'tidetrace-$_kind.zip',
      acceptedTypeGroups: const [
        XTypeGroup(label: '潮迹插件', extensions: ['zip']),
      ],
    );
    if (!mounted) return;
    if (location == null) {
      await SharePlus.instance.share(
        ShareParams(
          text: jsonEncode(workshop.current.toJson()),
          subject: '潮迹工坊项目',
        ),
      );
      return;
    }
    await perform(
      context,
      () => File(location.path).writeAsBytes(workshop.current.toZip()),
      success: '项目已导出；投稿仍需另行提交审核',
    );
  }
}
