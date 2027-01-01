import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/extensions/extension_controller.dart';
import 'package:tidetrace/extensions/plugin_sdk.dart';
import 'package:tidetrace/reading/plugins.dart';
import 'package:tidetrace/design/design.dart';

import 'market_test.dart' as fixtures;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a stale test index leaves the production channel available', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final index = fixtures.snapshot()..['revision'] = 16;
    final host = fixtures.market()..refresh(fixtures.encode(index));
    await store.put('extensionState', 'host', host.toJson());
    await store.put('extensionState', 'preferences', {'testMarket': true});
    final controller = await ExtensionController.load(
      store,
      fixtures.MarketTransport(fixtures.productionIndex(), const {}),
      PluginMarket.officialProductionOrigin,
    );
    addTearDown(controller.dispose);
    expect(controller.host.available, isFalse);
    expect(controller.host.availableFor('production'), isTrue);
  });

  testWidgets('withdrawal offers a reviewed rollback with fresh consent', (
    tester,
  ) async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final transport = fixtures.MarketTransport(fixtures.productionIndex(), {
      'artifacts/candidate.citation/1.0.0.json': fixtures.productionArtifact(
        '1.0.0',
      ),
    });
    final controller = await ExtensionController.load(
      store,
      transport,
      PluginMarket.officialProductionOrigin,
    );
    final host = controller.host;
    final plan = host.prepareMarket(
      fixtures.productionEntry(host, '1.1.0'),
      fixtures.productionArtifact('1.1.0'),
    );
    fixtures.confirm(host, plan);
    host.refresh(
      fixtures.productionIndex(withdrawn: true),
      channel: 'production',
    );
    expect(host.installed.single.enabled, isFalse);
    expect(host.listingsFor('production').single.manifest.version, '1.0.0');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [extensionProvider.overrideWith((ref) => controller)],
        child: MaterialApp(
          theme: themeFor(TideStyle.ocean, Brightness.light),
          home: const PluginsScreen(),
        ),
      ),
    );
    final rollback = find.text('回退至 1.0.0');
    await tester.ensureVisible(rollback);
    await tester.tap(rollback);
    await tester.pumpAndSettle();
    expect(find.text('本次新增权限'), findsOneWidget);
    expect(host.installed.single.manifest.version, '1.1.0');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(host.installed.single.enabled, isFalse);
  });
}
