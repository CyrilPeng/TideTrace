import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/analytics.dart';
import 'core/config.dart';
import 'core/network.dart';
import 'core/reader.dart';
import 'core/store.dart';
import 'design/design.dart';
import 'extensions/extension_controller.dart';
import 'sources/source_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TideBootstrap());
}

class TideBootstrap extends StatefulWidget {
  const TideBootstrap({super.key});

  @override
  State<TideBootstrap> createState() => _TideBootstrapState();
}

class _TideBootstrapState extends State<TideBootstrap> {
  late Future<(ReaderModel, ExtensionController, SourceController)> _future =
      _start();

  Future<(ReaderModel, ExtensionController, SourceController)> _start() async {
    final config = ReaderConfig.environment();
    final store = await LocalStore.open();
    final transport = Network();
    try {
      final model = ReaderModel(store, transport, config);
      await model.initialize();
      final extensions = await ExtensionController.load(
        store,
        transport,
        config.market,
      );
      final sources = await SourceController.load(store, transport);
      model.sourceDetail = sources.detail;
      unawaited(_flushAnalytics(model));
      return (model, extensions, sources);
    } catch (_) {
      transport.dispose();
      await store.close();
      rethrow;
    }
  }

  Future<void> _flushAnalytics(ReaderModel model) async {
    try {
      await AnalyticsService(
        model.store,
        model.transport,
        endpoint: model.config.feedback,
      ).flush();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<(ReaderModel, ExtensionController, SourceController)>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return TideApp(
              model: snapshot.data!.$1,
              extensions: snapshot.data!.$2,
              sources: snapshot.data!.$3,
            );
          }
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: themeFor(TideStyle.ocean, Brightness.light),
            home: Scaffold(
              body: Center(
                child: snapshot.hasError
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const TideMark(size: 64),
                            const SizedBox(height: 20),
                            const Text(
                              '本地阅读空间暂时无法打开',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              '请检查可用存储空间。重试不会删除现有内容。',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () =>
                                  setState(() => _future = _start()),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      )
                    : const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TideMark(size: 64),
                          SizedBox(height: 20),
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('正在打开你的阅读空间'),
                        ],
                      ),
              ),
            ),
          );
        },
      );
}
