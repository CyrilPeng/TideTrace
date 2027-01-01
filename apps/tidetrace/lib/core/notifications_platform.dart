import 'dart:async';
import 'dart:ui';

import 'package:background_fetch/background_fetch.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as timezone;

import 'config.dart';
import 'edition.dart';
import 'network.dart';
import 'notifications.dart';
import 'official.dart';
import 'store.dart';
import 'values.dart';

class SystemReminderBackend implements ReminderBackend {
  SystemReminderBackend({this.background = false});

  final bool background;
  final _plugin = FlutterLocalNotificationsPlugin();
  final _opens = StreamController<NotificationTarget>.broadcast();
  NotificationTarget? _pendingOpen;
  bool _available = false;
  bool _headlessRegistered = false;
  bool _backgroundEnabled = false;

  @override
  Stream<NotificationTarget> get opens => _opens.stream;

  @override
  NotificationTarget? takePendingOpen() {
    final result = _pendingOpen;
    _pendingOpen = null;
    return result;
  }

  @override
  Future<void> initialize() async {
    if (_available) return;
    try {
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      final initialized = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_notification'),
          iOS: darwin,
          macOS: darwin,
          linux: LinuxInitializationSettings(defaultActionName: '打开潮迹'),
          windows: WindowsInitializationSettings(
            appName: '潮迹',
            appUserModelId: 'CyrilPeng.TideTrace.Reader',
            guid: 'd65a8993-41b7-4b97-b2ee-69a4f981d947',
          ),
        ),
        onDidReceiveNotificationResponse: _receive,
      );
      _available = initialized ?? true;
      if (!_available) return;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _emit(parseNotificationPayload(launch?.notificationResponse?.payload));
      }
    } catch (_) {
      _available = false;
    }
  }

  void _receive(NotificationResponse response) =>
      _emit(parseNotificationPayload(response.payload));

  void _emit(NotificationTarget? target) {
    if (target == null) return;
    if (_opens.hasListener) {
      _opens.add(target);
    } else {
      _pendingOpen = target;
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!_available) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  MacOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  NotificationDetails _details({required bool deadline}) => NotificationDetails(
    android: AndroidNotificationDetails(
      deadline ? 'benefit_deadlines' : 'benefit_changes',
      deadline ? '福利截止提醒' : '福利条件变化',
      channelDescription: deadline ? '已关注资源的领取截止提醒' : '已关注资源的修订提醒',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    iOS: const DarwinNotificationDetails(),
    macOS: const DarwinNotificationDetails(),
    linux: const LinuxNotificationDetails(),
    windows: const WindowsNotificationDetails(),
  );

  @override
  Future<void> showChange(Story story) async {
    if (!_available) throw StateError('notifications unavailable');
    await _plugin.show(
      id: notificationId(story.key, deadline: false),
      title: '关注的福利有更新',
      body: '${story.title} · 第 ${story.revision} 次修订',
      payload: notificationPayload(story),
      notificationDetails: _details(deadline: false),
    );
  }

  @override
  Future<void> scheduleDeadline(Story story, DateTime date) async {
    if (!_available || defaultTargetPlatform == TargetPlatform.linux) return;
    if (defaultTargetPlatform == TargetPlatform.windows &&
        !MsixUtils.hasPackageIdentity()) {
      return;
    }
    await _plugin.zonedSchedule(
      id: notificationId(story.key, deadline: true),
      scheduledDate: timezone.TZDateTime.from(date.toUtc(), timezone.UTC),
      title: '关注的福利即将截止',
      body: story.title,
      payload: notificationPayload(story),
      notificationDetails: _details(deadline: true),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancelDeadline(String key) async {
    if (!_available) return;
    await _plugin.cancel(id: notificationId(key, deadline: true));
  }

  @override
  Future<void> cancel(String key) async {
    if (!_available) return;
    await _plugin.cancel(id: notificationId(key, deadline: false));
    await _plugin.cancel(id: notificationId(key, deadline: true));
  }

  @override
  Future<void> setBackgroundEnabled(bool enabled) async {
    if (background ||
        kIsWeb ||
        !const {
          TargetPlatform.android,
          TargetPlatform.iOS,
        }.contains(defaultTargetPlatform)) {
      return;
    }
    if (!enabled) {
      if (_backgroundEnabled) await BackgroundFetch.stop();
      _backgroundEnabled = false;
      return;
    }
    if (_backgroundEnabled) return;
    if (defaultTargetPlatform == TargetPlatform.android &&
        !_headlessRegistered) {
      _headlessRegistered = await BackgroundFetch.registerHeadlessTask(
        tideTraceHeadlessRefresh,
      );
      if (!_headlessRegistered) return;
    }
    await BackgroundFetch.configure(
      BackgroundFetchConfig(
        minimumFetchInterval: 60,
        stopOnTerminate: false,
        startOnBoot: true,
        enableHeadless: true,
        requiredNetworkType: NetworkType.ANY,
        requiresBatteryNotLow: true,
        requiresStorageNotLow: true,
      ),
      _onBackgroundFetch,
      _onBackgroundFetchTimeout,
    );
    _backgroundEnabled = true;
  }

  @override
  void close() {
    unawaited(_opens.close());
  }
}

Future<void>? _activeRefresh;

void _onBackgroundFetch(String taskId) {
  unawaited(_completeBackgroundTask(taskId));
}

void _onBackgroundFetchTimeout(String taskId) {
  unawaited(BackgroundFetch.finish(taskId));
}

@pragma('vm:entry-point')
void tideTraceHeadlessRefresh(HeadlessEvent event) {
  if (event.timeout) {
    unawaited(BackgroundFetch.finish(event.taskId));
    return;
  }
  unawaited(_completeBackgroundTask(event.taskId));
}

Future<void> _completeBackgroundTask(String taskId) async {
  try {
    await _runBackgroundRefresh();
  } catch (_) {
  } finally {
    await BackgroundFetch.finish(taskId);
  }
}

Future<void> _runBackgroundRefresh() =>
    _activeRefresh ??= _refreshReminders().whenComplete(() {
      _activeRefresh = null;
    });

Future<void> _refreshReminders() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final config = ReaderConfig.environment();
  final store = await LocalStore.open();
  final transport = Network();
  final backend = SystemReminderBackend(background: true);
  try {
    final reminders = await store.list('reminders');
    final settings = await store.get('settings', 'reader') ?? const {};
    if (reminders.isEmpty || !settings.flag('refresh', true)) return;
    final origins = await backgroundReminderOrigins(store, config, reminders);
    if (origins.isEmpty) return;
    final controller = ReminderController(store, backend);
    await controller.initialize();
    final service = ReadingService(
      store,
      transport,
      onRemindersRemoved: controller.cancelWithdrawn,
    );
    final editions = await Future.wait([
      for (final entry in origins.entries)
        _refreshBackgroundSpace(service, entry.key, entry.value),
    ]);
    final claims = await store.list('claims');
    for (final edition in editions.whereType<Edition>()) {
      await controller.synchronize(edition, reminders, settings, claims);
    }
  } finally {
    backend.close();
    transport.dispose();
    await store.close();
  }
}

Future<Map<String, Uri>> backgroundReminderOrigins(
  LocalStore store,
  ReaderConfig config,
  Map<String, Json> reminders,
) async {
  final origins = <String, Uri>{};
  final spaces = reminders.keys.map((key) => key.split(':').first).toSet();
  for (final space in spaces) {
    if (space == officialSpace) {
      if (!config.sample) origins[space] = config.readingOrigin;
      continue;
    }
    final provider = await store.get('providers', space);
    if (provider == null) continue;
    try {
      origins[space] = serverOrigin(provider.require('origin'), local: true);
    } on FormatException {
      continue;
    }
  }
  return origins;
}

Future<Edition?> _refreshBackgroundSpace(
  ReadingService service,
  String space,
  Uri origin,
) async {
  final request = service.refresh(space, origin);
  try {
    return await request.timeout(const Duration(seconds: 20));
  } on TimeoutException {
    service.cancel(space);
    try {
      await request;
    } catch (_) {}
    return null;
  } catch (_) {
    return null;
  }
}
