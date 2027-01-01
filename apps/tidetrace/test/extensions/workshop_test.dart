import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/extensions/plugin_sdk.dart';

final class WorkshopTransport implements Transport {
  final requests = <Uri>[];
  final methods = <String>[];
  final headers = <Map<String, String>>[];
  final bodies = <Object?>[];
  final responses = <Download>[];
  final pending = <Completer<Download>>[];
  Object? failure;

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) {
    requests.add(address);
    methods.add(method);
    this.headers.add(headers);
    bodies.add(body);
    if (failure != null) return Future.error(failure!);
    if (responses.isNotEmpty) return Future.value(responses.removeAt(0));
    final completer = Completer<Download>();
    pending.add(completer);
    return completer.future;
  }

  @override
  void dispose() {}
}

Download reply(Object value, [int status = 200]) =>
    Download(status, Uint8List.fromList(utf8.encode(jsonEncode(value))));

Download completion(Object content) => reply({
  'choices': [
    {
      'message': {'content': content is String ? content : jsonEncode(content)},
    },
  ],
});

Matcher workshopProblem(String code) => throwsA(
  isA<PluginProblem>().having((problem) => problem.code, 'code', code),
);

void main() {
  test(
    'offline theme edits retain radius, changes, undo redo and saved history',
    () {
      final workshop = PluginWorkshop(PluginProject.create('theme'));
      final original = workshop.current;
      workshop.editTheme({'fontSize': 19, 'lineHeight': 1.7}, radius: 12);
      expect(workshop.current.theme!['fontSize'], 19);
      expect(workshop.current.theme!['lineHeight'], 1.7);
      expect(workshop.overrides['radius'], 12);
      expect(
        workshop.changes.fields,
        containsAll(['theme.fontSize', 'theme.lineHeight']),
      );
      expect(workshop.canUndo, isTrue);
      workshop.undo();
      expect(workshop.current.digest, original.digest);
      expect(workshop.radius, 20);
      expect(workshop.canRedo, isTrue);
      workshop.redo();
      final restored = PluginWorkshop.fromJson(
        jsonDecode(jsonEncode(workshop.toJson())) as Map<String, dynamic>,
      );
      expect(restored.current.digest, workshop.current.digest);
      expect(restored.radius, 12);
      expect(restored.canUndo, isTrue);
      restored.undo();
      expect(restored.current.digest, original.digest);
    },
  );

  test(
    'strict theme paste rejects unknown fields and preserves last valid project',
    () {
      final workshop = PluginWorkshop(PluginProject.create('theme'));
      final before = workshop.current.digest;
      for (final source in [
        '{"seed":"#885032","script":"alert(1)"}',
        '{"seed":"#885032","manifest":{}}',
        '{"seed":"#FFFFFF","background":"#FFFFFF","text":"#FFFFFF"}',
        '{"background":"#FFF5E5"}',
        '[{"seed":"#885032"}]',
      ]) {
        expect(
          () => workshop.pasteTheme(source),
          throwsA(isA<PluginProblem>()),
        );
        expect(workshop.current.digest, before);
      }
      workshop.pasteTheme(
        '{"seed":"#885032","text":"#392B24","background":"#FFF5E5"}',
      );
      expect(workshop.current.theme!['seed'], '#885032');
      expect(workshop.current.theme!.containsKey('script'), isFalse);
      expect(workshop.canUndo, isTrue);
    },
  );

  test('share editing derives permissions and uses synthetic previews', () {
    final workshop = PluginWorkshop(PluginProject.create('share'));
    workshop.editShare('《{title}》\n作者：{author}\n{url}');
    expect(workshop.current.manifest.permissions, [
      'article.title',
      'article.author',
      'article.url',
    ]);
    expect(workshop.changes.added, ['article.author']);
    expect(workshop.current.sampleShares(), [
      '《潮汐间的灯塔》\n作者：林舟\nhttps://example.org/reading/tides',
      '《岸边的晨雾》\nhttps://example.org/reading/fog',
    ]);
    final before = workshop.current.digest;
    expect(
      () => workshop.editShare('{title}\nhttps://evil.example/{url}'),
      workshopProblem('TEMPLATE'),
    );
    expect(workshop.current.digest, before);
    workshop.editShare('{title}\n{url}');
    expect(workshop.changes.removed, ['article.author']);
    final restored = PluginProject.fromZip(workshop.current.toZip());
    expect(restored.toJson(), workshop.current.toJson());
  });

  test(
    'BYOK checks models and sends only constrained creative context',
    () async {
      final transport = WorkshopTransport()
        ..responses.addAll([
          reply({
            'data': [
              {'id': 'demo-model'},
            ],
          }),
          completion({
            'seed': '#885032',
            'background': '#FFF5E5',
            'text': '#392B24',
          }),
        ]);
      final model = WorkshopModel(
        baseUrl: 'https://api.example.org/v1/',
        model: 'demo-model',
      );
      expect(
        await model.checkConnection(
          transport,
          confirmed: true,
          apiKey: 'secret-key',
        ),
        ['demo-model'],
      );
      final workshop = PluginWorkshop(PluginProject.create('theme'));
      await workshop.generate(
        transport,
        model,
        '改成暖纸色',
        confirmed: true,
        apiKey: 'secret-key',
      );
      expect(transport.requests.map((uri) => uri.path), [
        '/v1/models',
        '/v1/chat/completions',
      ]);
      expect(transport.methods, ['GET', 'POST']);
      expect(
        transport.headers.every(
          (fields) => fields['Authorization'] == 'Bearer secret-key',
        ),
        isTrue,
      );
      final request =
          jsonDecode(transport.bodies.last! as String) as Map<String, dynamic>;
      expect(request['model'], 'demo-model');
      expect(request['messages'][1]['content'], '改成暖纸色');
      expect(transport.bodies.last.toString(), isNot(contains('文章正文')));
      expect(workshop.current.theme!['seed'], '#885032');
      expect(model.toJson().toString(), isNot(contains('secret-key')));
    },
  );

  test(
    'loopback generation needs no key and share output cannot grant permissions',
    () async {
      final transport = WorkshopTransport()
        ..responses.add(
          completion({'template': '{title}\n作者：{author}\n{url}'}),
        );
      final model = WorkshopModel(
        baseUrl: 'http://127.0.0.1:11434/v1',
        model: 'local',
      );
      final workshop = PluginWorkshop(PluginProject.create('share'));
      await workshop.generate(transport, model, '增加署名', confirmed: true);
      expect(transport.headers.single.containsKey('Authorization'), isFalse);
      expect(workshop.current.manifest.permissions, contains('article.author'));
      expect(
        workshop.current.sampleShares().last,
        '岸边的晨雾\nhttps://example.org/reading/fog',
      );
      final before = workshop.current.digest;
      transport.responses.add(
        completion({
          'template': '{title}\n{url}',
          'permissions': ['*'],
        }),
      );
      await expectLater(
        workshop.generate(transport, model, '越权', confirmed: true),
        throwsA(isA<PluginProblem>()),
      );
      expect(workshop.current.digest, before);
    },
  );

  test('failed generation and cancellation retain current work', () async {
    final transport = WorkshopTransport()
      ..responses.add(
        completion({
          'seed': '#885032',
          'text': '#FFFFFF',
          'background': '#FFFFFF',
        }),
      );
    final model = WorkshopModel(
      baseUrl: 'http://localhost:11434/v1',
      model: 'local',
    );
    final workshop = PluginWorkshop(PluginProject.create('theme'));
    final before = workshop.current.digest;
    await expectLater(
      workshop.generate(transport, model, '低对比度', confirmed: true),
      workshopProblem('CONTRAST'),
    );
    expect(workshop.current.digest, before);
    expect(workshop.error?.code, 'CONTRAST');
    final pending = workshop.generate(transport, model, '等待', confirmed: true);
    await Future<void>.delayed(Duration.zero);
    workshop.cancel();
    await expectLater(pending, workshopProblem('CANCELLED'));
    expect(workshop.current.digest, before);
    expect(workshop.isGenerating, isFalse);
  });

  test(
    'consent, endpoint and remote key failures happen before transport',
    () async {
      final transport = WorkshopTransport();
      final remote = WorkshopModel(
        baseUrl: 'https://api.example.org/v1',
        model: 'demo',
      );
      await expectLater(
        remote.checkConnection(transport, confirmed: false, apiKey: 'key'),
        workshopProblem('CONSENT'),
      );
      await expectLater(
        remote.checkConnection(transport, confirmed: true),
        workshopProblem('AUTH'),
      );
      expect(transport.requests, isEmpty);
      expect(
        () =>
            WorkshopModel(baseUrl: 'http://api.example.org/v1', model: 'demo'),
        workshopProblem('URL'),
      );
      expect(
        () => WorkshopModel(
          baseUrl: 'https://api.example.org/v1?key=secret',
          model: 'demo',
        ),
        workshopProblem('URL'),
      );
    },
  );
}
