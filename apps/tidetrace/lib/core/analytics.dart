import 'dart:convert';

import 'package:dio/dio.dart';

import 'network.dart';
import 'store.dart';
import 'values.dart';

final class AnalyticsReport {
  const AnalyticsReport(this.uploaded, this.pending, this.deferred);
  final int uploaded;
  final int pending;
  final bool deferred;
}

final class _Upload {
  _Upload(this.origin);
  final String origin;
  final cancel = CancelToken();
  late final Future<AnalyticsReport> result;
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
  static final _uploads = Expando<_Upload>();

  String get _origin => endpoint?.origin ?? '';

  bool _authorized(Json? settings) =>
      (settings?.flag('analytics') ?? false) &&
      settings?.str('analyticsOrigin') == _origin;

  Future<bool> get enabled async =>
      _authorized(await store.get('settings', 'reader'));

  Future<int> get pending async => (await store.list('metricsQueue')).length;

  Future<void> setEnabled(bool value) {
    final active = _uploads[store];
    if (!value || active?.origin != _origin) active?.cancel.cancel();
    return store.transaction(() async {
      final settings = await store.get('settings', 'reader');
      await _saveConsent(settings, value);
    });
  }

  Future<void> _saveConsent(Json? settings, bool value) async {
    if (!value || !_authorized(settings)) {
      for (final id in await store.ids('metricsQueue')) {
        await store.put('metricsQueue', id, null);
      }
    }
    await store.put('settings', 'reader', {
      ...?settings,
      'analytics': value,
      'analyticsOrigin': value ? _origin : '',
    });
  }

  Future<void> record(String bucket) async {
    if (!allowedBuckets.contains(bucket)) {
      throw ArgumentError.value(bucket, 'bucket', '未批准的统计用途');
    }
    try {
      await store.transaction(() async {
        if (!await enabled) return;
        final date = _date(now());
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

  Future<AnalyticsReport> flush() {
    final active = _uploads[store];
    if (active != null && !active.cancel.isCancelled) {
      if (active.origin == _origin) return active.result;
      active.cancel.cancel();
    }
    final upload = _Upload(_origin);
    _uploads[store] = upload;
    upload.result = _flush(upload.cancel).whenComplete(() {
      if (identical(_uploads[store], upload)) _uploads[store] = null;
    });
    return upload.result;
  }

  Future<AnalyticsReport> _flush(CancelToken cancel) async {
    final snapshot = await store.transaction(() async {
      final settings = await store.get('settings', 'reader');
      if (cancel.isCancelled) return null;
      if (!_authorized(settings)) {
        await _saveConsent(settings, false);
        return null;
      }
      await _prune();
      return store.list('metricsQueue');
    });
    if (snapshot == null) return AnalyticsReport(0, await pending, false);
    if (endpoint == null) {
      return AnalyticsReport(0, snapshot.length, true);
    }
    var uploaded = 0;
    for (final entry in snapshot.entries) {
      if (cancel.isCancelled) break;
      final id = entry.key;
      final data = entry.value;
      try {
        final response = await transport.fetch(
          endpoint!.resolve('/metrics'),
          method: 'POST',
          cancel: cancel,
          headers: const {
            'content-type': 'application/json',
            'accept-encoding': 'identity',
          },
          body: jsonEncode(data),
          limit: 64 * 1024,
        );
        response.ensureOk();
      } catch (_) {
        return AnalyticsReport(uploaded, await pending, !cancel.isCancelled);
      }
      await store.transaction(() async {
        final current = await store.get('metricsQueue', id);
        if (cancel.isCancelled || current == null) return;
        final delta = current.integer('count') - data.integer('count');
        await store.put(
          'metricsQueue',
          id,
          delta > 0 ? {...current, 'count': delta} : null,
        );
      });
      if (cancel.isCancelled) break;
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
    final utc = now().toUtc();
    final today = DateTime.utc(utc.year, utc.month, utc.day);
    final threshold = today.subtract(const Duration(days: 6));
    for (final entry in (await store.list('metricsQueue')).entries) {
      final date = parseTime('${entry.value.str('date')}T00:00:00Z');
      if (!_valid(entry.value, entry.key) ||
          date == null ||
          date.isBefore(threshold) ||
          date.isAfter(today)) {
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
