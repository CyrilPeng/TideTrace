import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

import '../core/reader.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import '../extensions/plugin_sdk.dart';

String aiKeyName(String endpoint, String model) =>
    'model-${stableId('$endpoint\n$model')}';

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  late final TextEditingController _endpoint;
  late final TextEditingController _model;
  final _key = TextEditingController();
  final _storage = const FlutterSecureStorage();

  @override
  void initState() {
    super.initState();
    final settings = ref.read(readerProvider).settings;
    _endpoint = TextEditingController(text: settings.str('aiEndpoint'));
    _model = TextEditingController(text: settings.str('aiModel'));
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    return Screen(
      title: '个人 AI 服务',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HintBox(
            '不提供免费公共 AI 额度，也不会自动发送文章。你可以接入自己的 OpenAI 兼容 API 或环回本地模型；每次请求都单独确认接收方与用途。',
            title: '密钥由你掌握',
          ),
          const Section('OpenAI 兼容接入'),
          Surface(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  controller: _endpoint,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'API 根地址',
                    hintText:
                        'https://provider.example/v1 或 http://127.0.0.1:11434/v1',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _model,
                  decoration: const InputDecoration(
                    labelText: '模型名称',
                    hintText: '由服务商提供的模型 ID',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _key,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'API 密钥',
                    helperText: '远程服务必填，本地模型可留空。保存到系统安全存储。',
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('保存配置'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _check,
                      icon: const Icon(Icons.network_check),
                      label: const Text('确认并测试连接'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Surface(
            child: Column(
              children: [
                ActionRow(
                  Icons.radar,
                  '没有 API？查看福利雷达',
                  () => context.go('/benefits'),
                  subtitle: '区分网页赠额和可调用的 API；领取后请回来手动填写',
                ),
                ActionRow(
                  Icons.auto_awesome,
                  '继续前往潮迹工坊',
                  () => context.push('/workshop'),
                  subtitle: '未配置模型也能离线编辑、粘贴参数和导出作品',
                ),
              ],
            ),
          ),
          const Section('数据边界'),
          const Text(
            '仅发送你主动输入的创作需求与受限主题/模板参数，不发送私人文章、订阅清单、搜索词、收藏或历史。费用、配额与隐私政策由所选服务商决定。',
          ),
          if (model.config.feedback == null)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text('当前没有配置赞助或统计接收方，不会自动推荐或连接第三方服务。'),
            ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    await perform(context, () async {
      final model = WorkshopModel(
        baseUrl: _endpoint.text.trim(),
        model: _model.text.trim(),
      );
      if (!model.isLocal && _key.text.trim().isEmpty) {
        throw const UserProblem('远程模型需要 API 密钥');
      }
      await ref.read(readerProvider).configure({
        'aiEndpoint': model.endpoint,
        'aiModel': model.model,
      });
      await _storage.write(
        key: aiKeyName(model.endpoint, model.model),
        value: _key.text.trim(),
      );
    }, success: '非敏感配置与密钥已分别保存');
  }

  Future<void> _check() async {
    try {
      final model = WorkshopModel(
        baseUrl: _endpoint.text.trim(),
        model: _model.text.trim(),
      );
      if (!await confirm(
        context,
        title: '测试这个模型服务？',
        body:
            '接收方：${model.endpoint}\n模型：${model.model}\n操作：读取模型列表\n可能产生服务商费用或访问日志。不会发送文章。',
        accept: '确认并连接',
      )) {
        return;
      }
      final key =
          await _storage.read(key: aiKeyName(model.endpoint, model.model)) ??
          (_key.text.trim().isEmpty ? null : _key.text.trim());
      if (!mounted) return;
      await perform(context, () async {
        final models = await model.checkConnection(
          ref.read(readerProvider).transport,
          confirmed: true,
          apiKey: key,
        );
        if (mounted) flash(context, '连接成功，可读取 ${models.length} 个模型标识');
      });
    } catch (error) {
      if (mounted) flash(context, publicError(error));
    }
  }
}
