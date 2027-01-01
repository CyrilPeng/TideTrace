import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/app.dart';

import 'app_test.dart' show fixture;

const _capture = bool.fromEnvironment('TIDETRACE_VISUAL_QA');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'key screens fit all widths, themes and brightness modes',
    (tester) async {
      const appLinksChannel = MethodChannel('com.llfbandit.app_links/events');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(appLinksChannel, (call) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(appLinksChannel, null),
      );
      final (model, extensions, sources, transport) = await fixture();
      addTearDown(model.dispose);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Future<void> settle() async {
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.pumpWidget(
        TideApp(model: model, extensions: extensions, sources: sources),
      );
      await settle();

      Future<void> selectTab(String label, IconData icon) async {
        final mobile = tester.view.physicalSize.width < 720;
        final target = mobile
            ? find.byWidgetPredicate(
                (widget) =>
                    widget is NavigationDestination && widget.label == label,
              )
            : find.descendant(
                of: find.byType(NavigationRail),
                matching: find.byIcon(icon),
              );
        await tester.tap(target);
        await settle();
      }

      Future<void> open(String page) async {
        switch (page) {
          case 'home':
            return;
          case 'event':
            await tester.tap(find.text('免费 AI 额度调整，老用户需要做什么？'));
          case 'benefits':
            await selectTab('福利', Icons.radar_outlined);
            return;
          case 'workshop':
            await selectTab('发现', Icons.explore_outlined);
            await tester.tap(find.text('用一句话，创造属于你的阅读体验'));
          case 'settings':
            await selectTab('我的', Icons.person_outline);
            await tester.ensureVisible(find.text('启动、联网与隐私'));
            await settle();
            await tester.tap(find.text('启动、联网与隐私'));
        }
        await settle();
      }

      Future<void> close(String page) async {
        if (page == 'event' || page == 'workshop' || page == 'settings') {
          final back = find.byType(BackButton);
          await tester.tap(
            back.evaluate().isNotEmpty ? back : find.byTooltip('关闭阅读'),
          );
          await settle();
        }
        if (page != 'home' && page != 'event') {
          await selectTab('首页', Icons.home_outlined);
        }
      }

      Future<void> verify(String label, String route) async {
        expect(tester.takeException(), isNull, reason: label);
        expect(find.byType(Scaffold), findsWidgets, reason: label);
        expect(find.byType(ListView), findsWidgets, reason: label);
        if (route == '/' || route == '/benefits') {
          final width = tester.view.physicalSize.width;
          expect(
            find.byType(NavigationBar),
            width < 720 ? findsOneWidget : findsNothing,
            reason: label,
          );
          expect(
            find.byType(NavigationRail),
            width >= 720 ? findsOneWidget : findsNothing,
            reason: label,
          );
        }
        if (_capture) {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../build/visual_qa/$label.png'),
          );
        }
      }

      const pages = {
        'home': '/',
        'event': '/reader/sample/signal',
        'benefits': '/benefits',
        'workshop': '/workshop',
        'settings': '/settings',
      };
      const styles = ['ocean', 'orchard', 'quiet', 'journal', 'desk'];
      const sizes = [Size(360, 800), Size(800, 900), Size(1280, 900)];

      for (final size in sizes) {
        tester.view.physicalSize = size;
        for (final style in styles) {
          for (final brightness in ['light', 'dark']) {
            await model.configure({
              'style': style,
              'brightness': brightness,
              'compact': style == 'desk',
            });
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            for (final page in pages.entries) {
              await open(page.key);
              await verify(
                '${size.width.toInt()}/$style/$brightness/${page.key}',
                page.value,
              );
              await close(page.key);
            }
          }
        }
      }

      expect(transport.requests, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
