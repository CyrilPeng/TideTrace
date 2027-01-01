import 'dart:async';
import 'dart:convert';

import 'edition.dart';
import 'store.dart';
import 'values.dart';

const defaultQuietStart = 22 * 60;
const defaultQuietEnd = 7 * 60;
const deadlineLead = Duration(hours: 2);

class NotificationTarget {
  const NotificationTarget(this.space, this.id);

  final String space;
  final String id;

  String get key => '$space:$id';

  String get location =>
      '/reader/${Uri.encodeComponent(space)}/${Uri.encodeComponent(id)}';

  @override
  bool operator ==(Object other) =>
      other is NotificationTarget && other.space == space && other.id == id;

  @override
  int get hashCode => Object.hash(space, id);
}

String notificationPayload(Story story) =>
    jsonEncode({'version': 1, 'space': story.space, 'id': story.id});

NotificationTarget? parseNotificationPayload(String? payload) {
  if (payload == null || payload.isEmpty || payload.length > 4096) return null;
  try {
    final data = jsonObject(jsonDecode(payload));
    if (data['version'] != 1) return null;
    return NotificationTarget(
      identifier(data.require('space')),
      identifier(data.require('id')),
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

int notificationId(String key, {required bool deadline}) {
  final digest = stableId('${deadline ? 'deadline' : 'change'}:$key');
  return int.parse(digest.substring(0, 8), radix: 16) & 0x7fffffff;
}

class QuietHours {
  const QuietHours(this.start, this.end);

  const QuietHours.standard() : this(defaultQuietStart, defaultQuietEnd);

  final int start;
  final int end;

  factory QuietHours.fromSettings(Json settings) => QuietHours(
    _validMinute(settings['quietStart'], defaultQuietStart),
    _validMinute(settings['quietEnd'], defaultQuietEnd),
  );

  static int _validMinute(Object? value, int fallback) =>
      value is int && value >= 0 && value < 1440 ? value : fallback;

  bool contains(DateTime date) {
    if (start == end) return false;
    final local = date.toLocal();
    final minute = local.hour * 60 + local.minute;
    return start < end
        ? minute >= start && minute < end
        : minute >= start || minute < end;
  }

  DateTime allowAt(DateTime date) {
    if (!contains(date)) return date;
    final local = date.toLocal();
    var allowed = DateTime(
      local.year,
      local.month,
      local.day,
      end ~/ 60,
      end % 60,
    );
    if (start > end && local.hour * 60 + local.minute >= start) {
      allowed = DateTime(
        local.year,
        local.month,
        local.day + 1,
        end ~/ 60,
        end % 60,
      );
    }
    return allowed;
  }

  DateTime? deadlineFor(Story story, DateTime now) {
    final ends = story.deal.ends;
    if (ends == null) return null;
    final proposed = ends.subtract(deadlineLead);
    if (!proposed.isAfter(now)) return null;
    final allowed = allowAt(proposed);
    return allowed.isBefore(ends) ? allowed : null;
  }
}

abstract interface class ReminderBackend {
  Stream<NotificationTarget> get opens;
  NotificationTarget? takePendingOpen();
  Future<void> initialize();
  Future<bool> requestPermission();
  Future<void> showChange(Story story);
  Future<void> scheduleDeadline(Story story, DateTime date);
  Future<void> cancelDeadline(String key);
  Future<void> cancel(String key);
  Future<void> setBackgroundEnabled(bool enabled);
  void close();
}

class ReminderController {
  ReminderController(this.store, this.backend, {DateTime Function()? clock})
    : now = clock ?? DateTime.now;

  final LocalStore store;
  final ReminderBackend backend;
  final DateTime Function() now;

  Stream<NotificationTarget> get opens => backend.opens;
  NotificationTarget? takePendingOpen() => backend.takePendingOpen();

  Future<void> initialize() async {
    try {
      await backend.initialize();
    } catch (_) {}
  }

  Future<void> enable(Story story, QuietHours quiet) async {
    final granted = await backend.requestPermission();
    if (!granted) {
      throw const UserProblem('未获得系统通知权限。阅读与关注不受影响，可在系统设置中允许通知后重试。');
    }
    await store.put('reminders', story.key, {
      'kind': 'change',
      'revision': story.revision,
    });
    await _scheduleDeadline(story, quiet, false);
  }

  Future<void> disable(String key) async {
    await store.put('reminders', key, null);
    try {
      await backend.cancel(key);
    } catch (_) {}
  }

  Future<void> cancelDeadline(String key) async {
    try {
      await backend.cancelDeadline(key);
    } catch (_) {}
  }

  Future<void> scheduleDeadline(Story story, QuietHours quiet, bool claimed) =>
      _scheduleDeadline(story, quiet, claimed);

  Future<void> _scheduleDeadline(
    Story story,
    QuietHours quiet,
    bool claimed,
  ) async {
    if (claimed) {
      await cancelDeadline(story.key);
      return;
    }
    final date = quiet.deadlineFor(story, now());
    if (date == null) {
      await cancelDeadline(story.key);
      return;
    }
    try {
      await backend.scheduleDeadline(story, date);
    } catch (_) {}
  }

  Future<void> synchronize(
    Edition edition,
    Map<String, Json> previous,
    Json settings,
    Map<String, Json> claims,
  ) async {
    final current = await store.list('reminders');
    for (final key in previous.keys.where((key) => !current.containsKey(key))) {
      try {
        await backend.cancel(key);
      } catch (_) {}
    }
    final quiet = QuietHours.fromSettings(settings);
    final stories = {for (final story in edition.stories) story.key: story};
    for (final entry in current.entries) {
      if (!entry.key.startsWith('${edition.space}:')) continue;
      final story = stories[entry.key];
      if (story == null) {
        await disable(entry.key);
        continue;
      }
      await _scheduleDeadline(story, quiet, claims.containsKey(story.key));
      if (story.revision <= entry.value.integer('revision') ||
          quiet.contains(now())) {
        continue;
      }
      try {
        await backend.showChange(story);
        await store.put('reminders', story.key, {
          ...entry.value,
          'kind': 'change',
          'revision': story.revision,
          'notified_at': stamp(now()),
        });
      } catch (_) {}
    }
  }

  Future<void> reschedule(
    Iterable<Edition> editions,
    Json settings,
    Map<String, Json> claims,
  ) async {
    final reminders = await store.list('reminders');
    final quiet = QuietHours.fromSettings(settings);
    for (final edition in editions) {
      for (final story in edition.stories) {
        if (!reminders.containsKey(story.key)) continue;
        await _scheduleDeadline(story, quiet, claims.containsKey(story.key));
      }
    }
  }

  Future<void> setBackgroundEnabled(bool enabled) async {
    try {
      await backend.setBackgroundEnabled(enabled);
    } catch (_) {}
  }

  void close() => backend.close();
}
