import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/edition.dart';
import 'core/notifications.dart';
import 'core/reader.dart';
import 'core/values.dart';
import 'design/design.dart';
import 'design/widgets.dart';
import 'extensions/extension_controller.dart';
import 'l10n/strings.dart';
import 'reading/ai_settings.dart';
import 'reading/archives.dart';
import 'reading/article.dart';
import 'reading/benefits.dart';
import 'reading/collections.dart';
import 'reading/discover.dart';
import 'reading/home.dart';
import 'reading/library.dart';
import 'reading/messages.dart';
import 'reading/plugins.dart';
import 'reading/search.dart';
import 'reading/settings.dart';
import 'reading/sources.dart';
import 'reading/subscriptions.dart';
import 'reading/sync.dart';
import 'reading/workshop.dart';
import 'sources/source_controller.dart';

class TideApp extends StatefulWidget {
  const TideApp({
    super.key,
    required this.model,
    required this.extensions,
    required this.sources,
  });
  final ReaderModel model;
  final ExtensionController extensions;
  final SourceController sources;

  @override
  State<TideApp> createState() => _TideAppState();
}

class _TideAppState extends State<TideApp> with WidgetsBindingObserver {
  late final GoRouter _router;
  final _links = AppLinks();
  StreamSubscription<Uri>? _subscription;
  StreamSubscription<NotificationTarget>? _notificationSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = _createRouter(widget.model);
    _notificationSubscription = widget.model.reminders.opens.listen(
      _openTarget,
    );
    final pending = widget.model.reminders.takePendingOpen();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openTarget(pending);
      });
    }
    _subscription = _links.uriLinkStream.listen(_openLink);
    _links
        .getInitialLink()
        .then((link) {
          if (link != null) _openLink(link);
        })
        .catchError((_) {});
    _refresh();
  }

  void _refresh() {
    unawaited(widget.model.refresh(automatic: true).catchError((_) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _openTarget(NotificationTarget target) {
    if (!mounted) return;
    _router.push(target.location);
  }

  void _openLink(Uri link) {
    final id = widget.model.config.linkedItem(link);
    if (id == null) return;
    _openTarget(NotificationTarget(widget.model.primary, id));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    unawaited(_notificationSubscription?.cancel());
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      readerProvider.overrideWith((ref) => widget.model),
      extensionProvider.overrideWith((ref) => widget.extensions),
      sourceProvider.overrideWith((ref) => widget.sources),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        final settings = ref.watch(readerProvider).settings;
        final overrides = ref.watch(extensionProvider).themeOverrides;
        final style = TideStyle.from(settings.str('style'));
        return MaterialApp.router(
          title: '潮迹 · TideTrace',
          debugShowCheckedModeBanner: false,
          routerConfig: _router,
          localizationsDelegates: Strings.localizationsDelegates,
          supportedLocales: Strings.supportedLocales,
          locale: const Locale('zh'),
          theme: themeFor(
            style,
            Brightness.light,
            compact: settings.flag('compact'),
            overrides: overrides,
          ),
          darkTheme: themeFor(
            style,
            Brightness.dark,
            compact: settings.flag('compact'),
            overrides: overrides,
          ),
          themeMode: switch (settings.str('brightness', 'system')) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          builder: (context, child) => CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyK,
                control: true,
              ): () =>
                  _router.push('/search'),
              const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
                  _router.push('/search'),
            },
            child: Focus(
              autofocus: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
      },
    ),
  );
}

GoRouter _createRouter(ReaderModel model) => GoRouter(
  initialLocation: model.initialTab == 1 ? '/subscriptions' : '/',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => TideShell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/subscriptions',
              builder: (context, state) => const SubscriptionsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/benefits',
              builder: (context, state) => const BenefitsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/discover',
              builder: (context, state) => const DiscoverScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/library',
              builder: (context, state) => const LibraryScreen(),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/reader/:space/:id',
      builder: (context, state) => _ReaderRoute(
        space: state.pathParameters['space']!,
        id: state.pathParameters['id']!,
      ),
    ),
    GoRoute(path: '/search', builder: (context, state) => const SearchScreen()),
    GoRoute(
      path: '/messages',
      builder: (context, state) => const MessagesScreen(),
    ),
    GoRoute(
      path: '/archives',
      builder: (context, state) => const ArchivesScreen(),
    ),
    GoRoute(
      path: '/collections/:bucket',
      builder: (context, state) =>
          CollectionsScreen(bucket: state.pathParameters['bucket']!),
    ),
    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsScreen(),
    ),
    GoRoute(
      path: '/appearance',
      builder: (context, state) => const AppearanceScreen(),
    ),
    GoRoute(
      path: '/providers',
      builder: (context, state) => const ProvidersScreen(),
    ),
    GoRoute(
      path: '/plugins',
      builder: (context, state) => const PluginsScreen(),
    ),
    GoRoute(
      path: '/workshop',
      builder: (context, state) => const WorkshopScreen(),
    ),
    GoRoute(
      path: '/ai-settings',
      builder: (context, state) => const AiSettingsScreen(),
    ),
    GoRoute(path: '/sync', builder: (context, state) => const SyncScreen()),
    GoRoute(
      path: '/extension-sources',
      builder: (context, state) => const ExtensionSourcesScreen(),
    ),
    GoRoute(path: '/about', builder: (context, state) => const AboutScreen()),
  ],
  errorBuilder: (context, state) => Screen(
    title: '页面不存在',
    child: Blank(
      '找不到这个页面',
      '链接可能已失效，或当前版本不支持该入口。',
      action: FilledButton(
        onPressed: () => context.go('/'),
        child: const Text('回到首页'),
      ),
    ),
  ),
);

class _ReaderRoute extends ConsumerWidget {
  const _ReaderRoute({required this.space, required this.id});
  final String space;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final key = '$space:$id';
    return FutureBuilder<Story?>(
      future: model.lookup(key),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Screen(
              title: '正在读取',
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return const Screen(
            title: '内容不可用',
            child: Blank(
              '没有找到这篇文章',
              '它可能已撤回、尚未同步到本机，或链接不属于当前来源。',
              icon: Icons.unpublished_outlined,
            ),
          );
        }
        return ReaderScreen(key: ValueKey(key), story: snapshot.data!);
      },
    );
  }
}

class TideShell extends StatelessWidget {
  const TideShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  static const _destinations = [
    ('首页', Icons.home_outlined, Icons.home),
    ('订阅', Icons.rss_feed, Icons.rss_feed),
    ('福利', Icons.radar_outlined, Icons.radar),
    ('发现', Icons.explore_outlined, Icons.explore),
    ('我的', Icons.person_outline, Icons.person),
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1100 + 196;
      final rail = constraints.maxWidth >= 720;
      return Scaffold(
        body: Row(
          children: [
            if (rail) ...[
              NavigationRail(
                extended: wide,
                minExtendedWidth: 196,
                selectedIndex: shell.currentIndex,
                onDestinationSelected: _select,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: wide
                      ? const Row(
                          children: [
                            SizedBox(width: 12),
                            TideMark(size: 34),
                            SizedBox(width: 10),
                            Text(
                              '潮迹',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 20,
                              ),
                            ),
                          ],
                        )
                      : const TideMark(size: 34),
                ),
                destinations: [
                  for (final item in _destinations)
                    NavigationRailDestination(
                      icon: Icon(item.$2),
                      selectedIcon: Icon(item.$3),
                      label: Text(item.$1),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(child: shell),
          ],
        ),
        bottomNavigationBar: rail
            ? null
            : NavigationBar(
                selectedIndex: shell.currentIndex,
                onDestinationSelected: _select,
                destinations: [
                  for (final item in _destinations)
                    NavigationDestination(
                      icon: Icon(item.$2),
                      selectedIcon: Icon(item.$3),
                      label: item.$1,
                    ),
                ],
              ),
      );
    },
  );

  void _select(int index) =>
      shell.goBranch(index, initialLocation: index == shell.currentIndex);
}
