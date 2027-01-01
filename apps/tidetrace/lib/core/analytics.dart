import 'dart:convert';

import 'network.dart';
import 'store.dart';
import 'values.dart';

final class AnalyticsReport {
  const AnalyticsReport(this.uploaded, this.pending, this.deferred);
  final int uploaded;
  final int pending;
  final bool deferred;
}

final class AnalyticsService {
  AnalyticsService(
    this.store,
    this.transport, {
    this.endpoint,
    DateTime Function()? clock,
  }) : now = clock ?? DateTime.now;

  static const allowedBuckets = {
    'theme_preview',
    'theme_save',
    'download_click',
    'deal_click',
    'page_view',
  };

  final LocalStore store;
  final Transport transport;
  final Uri? endpoint;
  final DateTime Function() now;

  String get _origin => endpoint?.origin ?? '';

  Future<bool> get enabled async {
    final settings = await store.get('settings', 'reader');
    return (settings?.flag('analytics') ?? false) &&
        settings?.str('analyticsOrigin') == _origin;
  }

  Future<int> get pending async => (await store.list('metricsQueue')).length;

  Future<void> setEnabled(bool value) async {
    final settings =
        await store.get('settings', 'reader') ?? <String, dynamic>{};
    if (!value) {
      await store.transaction(() async {
        for (final id in await store.ids('metricsQueue')) {
          await store.put('metricsQueue', id, null);
        }
        await store.put('settings', 'reader', {
          ...settings,
          'analytics': false,
          'analyticsOrigin': '',
        });
      });
      return;
    }
    await store.transaction(() async {
      if (settings.str('analyticsOrigin') != _origin) {
        for (final id in await store.ids('metricsQueue')) {
          await store.put('metricsQueue', id, null);
        }
      }
      await store.put('settings', 'reader', {
        ...settings,
        'analytics': true,
        'analyticsOrigin': _origin,
      });
    });
  }

  Future<void> record(String bucket) async {
    if (!allowedBuckets.contains(bucket)) {
      throw ArgumentError.value(bucket, 'bucket', '未批准的统计用途');
    }
    try {
      if (!await enabled) return;
      final date = _date(now());
      await store.transaction(() async {
        await _prune();
        final id = '$date/$bucket';
        final current = await store.get('metricsQueue', id);
        final count = current?.integer('count') ?? 0;
        if (count >= 1000) return;
        await store.put('metricsQueue', id, {
          'date': date,
          'bucket': bucket,
          'count': count + 1,
        });
      });
    } catch (_) {}
  }

  Future<AnalyticsReport> flush() async {
    if (!await enabled) {
      await setEnabled(false);
      return const AnalyticsReport(0, 0, false);
    }
    if (endpoint == null) {
      return AnalyticsReport(0, await pending, true);
    }
    await store.transaction(_prune);
    final entries = (await store.list('metricsQueue')).entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    var uploaded = 0;
    for (final entry in entries) {
      final id = entry.key;
      final data = entry.value;
      if (!_valid(data, id)) {
        await store.put('metricsQueue', id, null);
        continue;
      }
      try {
        final response = await transport.fetch(
          endpoint!.resolve('/metrics'),
          method: 'POST',
          headers: const {
            'content-type': 'application/json',
            'accept-encoding': 'identity',
          },
          body: jsonEncode(data),
          limit: 64 * 1024,
        );
        response.ensureOk();
      } catch (_) {
        return AnalyticsReport(uploaded, await pending, true);
      }
      await store.transaction(() async {
        final current = await store.get('metricsQueue', id);
        if (current == null) return;
        final delta = current.integer('count') - data.integer('count');
        await store.put(
          'metricsQueue',
          id,
          delta > 0 ? {...current, 'count': delta} : null,
        );
      });
      uploaded++;
    }
    return AnalyticsReport(uploaded, await pending, false);
  }

  bool _valid(Json data, String id) {
    final date = data.str('date');
    final bucket = data.str('bucket');
    final count = data.integer('count');
    return id == '$date/$bucket' &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
        parseTime('${date}T00:00:00Z') != null &&
        allowedBuckets.contains(bucket) &&
        count > 0 &&
        count <= 1000 &&
        data.length == 3;
  }

  Future<void> _prune() async {
    final threshold = now().toUtc().subtract(const Duration(days: 7));
    for (final entry in (await store.list('metricsQueue')).entries) {
      final date = parseTime('${entry.value.str('date')}T00:00:00Z');
      if (!_valid(entry.value, entry.key) ||
          date == null ||
          date.isBefore(
            DateTime.utc(threshold.year, threshold.month, threshold.day),
          )) {
        await store.put('metricsQueue', entry.key, null);
      }
    }
    final remaining = await store.ids('metricsQueue');
    if (remaining.length <= 64) return;
    remaining.sort();
    for (final id in remaining.take(remaining.length - 64)) {
      await store.put('metricsQueue', id, null);
    }
  }

  static String _date(DateTime value) {
    final utc = value.toUtc();
    return '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
  }
}
