import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/network.dart';
import '../core/edition.dart';
import '../core/store.dart';
import '../core/values.dart';
import 'plugin_sdk.dart';

final extensionProvider = ChangeNotifierProvider<ExtensionController>((ref) {
  throw StateError('扩展宿主尚未初始化');
});

String hostPlatform() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  return 'linux';
}

class ExtensionController extends ChangeNotifier {
  ExtensionController._(
    this.store,
    this.transport,
    this.host,
    this.market,
    this.productionMarket,
    this._preferences,
  ) {
    _clearInvalidShare();
  }

  final LocalStore store;
  final Transport transport;
  final PluginHost host;
  final PluginMarket? market;
  final PluginMarket? productionMarket;
  Json _preferences;
  bool _closed = false;

  static Future<ExtensionController> load(
    LocalStore store,
    Transport transport,
    Uri? marketOrigin,
  ) async {
    final state = await store.get('extensionState', 'host');
    final preferences =
        await store.get('extensionState', 'preferences') ?? const {};
    final production =
        marketOrigin != null &&
        marketOrigin.origin == PluginMarket.officialProductionOrigin.origin;
    final host = PluginHost(
      platform: hostPlatform(),
      testMarket: preferences.flag('testMarket'),
      productionMarket: production,
      developerMode: preferences.flag('developerMode'),
      state: state,
    );
    final controller = ExtensionController._(
      store,
      transport,
      host,
      !production && marketOrigin != null
          ? PluginMarket(transport, marketOrigin)
          : null,
      production ? PluginMarket.production(transport, marketOrigin) : null,
      preferences,
    );
    if (production) {
      try {
        await controller.refresh(channel: 'production');
      } catch (_) {
        host.offline(channel: 'production');
      }
    }
    if (host.testMarket) {
      try {
        await controller.refresh();
      } catch (_) {
        host.offline(channel: 'test');
      }
    }
    return controller;
  }

  bool get testMarket => host.testMarket;
  bool get hasProductionMarket => productionMarket != null;
  bool get developerMode => host.developerMode;
  String? get activeTheme => _preferences.str('activeTheme').isEmpty
      ? null
      : _preferences.str('activeTheme');
  String? get activeShare {
    final key = _preferences.str('activeShare');
    return host.canShare(key) ? key : null;
  }

  void _clearInvalidShare() {
    if (_preferences.containsKey('activeShare') && activeShare == null) {
      _preferences = {..._preferences}..remove('activeShare');
    }
  }

  Json get themeOverrides {
    final key = activeTheme;
    if (key == null) return const {};
    try {
      return host.theme(key);
    } catch (_) {
      return const {};
    }
  }

  Future<Uint8List> _asset(String path) async {
    final data = await rootBundle.load('assets/market/$path');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  Future<void> refresh({String channel = 'test'}) async {
    if (channel == 'production') {
      final configured = productionMarket;
      if (configured == null) {
        throw const PluginProblem('CHANNEL', 'channel', '此构建未配置正式市场');
      }
      await configured.refresh(host);
    } else if (market == null) {
      host.refresh(await _asset('index.json'), channel: channel);
    } else {
      await market!.refresh(host);
    }
    await _save();
  }

  Future<PluginPlan> prepareEntry(
    MarketEntry entry, {
    bool rollback = false,
  }) async {
    if (entry.channel == 'production') {
      final configured = productionMarket;
      if (configured == null) {
        throw const PluginProblem('CHANNEL', 'channel', '此构建未配置正式市场');
      }
      return configured.prepare(host, entry, rollback: rollback);
    }
    if (market == null) {
      return host.prepareMarket(
        entry,
        await _asset(entry.artifact!),
        rollback: rollback,
      );
    }
    return market!.prepare(host, entry, rollback: rollback);
  }

  Future<void> setTestMarket(bool value) async {
    host.testMarket = value;
    _preferences = {..._preferences, 'testMarket': value};
    if (value) {
      await refresh();
    } else {
      await _save();
    }
  }

  Future<void> setDeveloperMode(bool value) async {
    host.developerMode = value;
    _preferences = {..._preferences, 'developerMode': value};
    await _save();
  }

  Future<void> install(PluginPlan plan, Iterable<String> allow) async {
    host.install(plan, confirmed: true, allow: allow);
    await _save();
  }

  Future<void> disable(String key) async {
    host.disable(key);
    await _save();
  }

  Future<void> remove(String key) async {
    host.remove(key);
    await _save();
  }

  Future<void> selectTheme(String? key) async {
    if (key != null) host.theme(key);
    _preferences = {..._preferences, 'activeTheme': key};
    await _save();
  }

  Future<void> selectShare(String? key) async {
    if (key != null) {
      host.share(
        key,
        title: '预览',
        url: 'https://tidetrace.example/article/sample',
      );
    }
    _preferences = {..._preferences, 'activeShare': key};
    await _save();
  }

  String share(String key, Story story) => host.share(
    key,
    title: story.title,
    url: story.url,
    author: story.author.isEmpty ? null : story.author,
  );

  Future<void> _save() async {
    _clearInvalidShare();
    await store.transaction(() async {
      await store.put('extensionState', 'host', host.toJson());
      await store.put('extensionState', 'preferences', _preferences);
    });
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
