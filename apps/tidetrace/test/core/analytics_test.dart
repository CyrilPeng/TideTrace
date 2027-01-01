import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/analytics.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';

final class MetricsTransport implements Transport {
  int status = 202;
  final bodies = <Json>[];
  CancelToken? active;
  Future<void> Function()? onPost;

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    expect(address.path, '/metrics');
    expect(method, 'POST');
    active = cancel;
    bodies.add(jsonDecode(body! as String) as Json);
    await onPost?.call();
    return Download(status, Uint8List(0));
  }

  @override
  void dispose() {}
}

void main() {
  late LocalStore store;
  late MetricsTransport transport;
  late AnalyticsService analytics;

  setUp(() {
    store = LocalStore.memory();
    transport = MetricsTransport();
    analytics = AnalyticsService(
      store,
      transport,
      endpoint: Uri.parse('https://api.tidetrace.example'),
      clock: () => DateTime.utc(2027, 1, 8),
    );
  });

  tearDown(() => store.close());

  test('is opt-in and aggregates only approved public buckets', () async {
    await analytics.record('theme_preview');
    expect(await analytics.pending, 0);
    expect(transport.bodies, isEmpty);
    await analytics.setEnabled(true);
    await analytics.record('theme_preview');
    await analytics.record('theme_preview');
    await analytics.record('page_view');
    expect(await analytics.pending, 2);
    expect(
      (await store.get('metricsQueue', '2027-01-08/theme_preview'))?['count'],
      2,
    );
    expect(() => analytics.record('search_query'), throwsArgumentError);
  });

  test('uploads daily counters and preserves concurrent increments', () async {
    await analytics.setEnabled(true);
    await analytics.record('theme_save');
    transport.onPost = () => analytics.record('theme_save');
    final report = await analytics.flush();
    expect(report.uploaded, 1);
    expect(transport.bodies.single, {
      'date': '2027-01-08',
      'bucket': 'theme_save',
      'count': 1,
    });
    expect(
      (await store.get('metricsQueue', '2027-01-08/theme_save'))?['count'],
      1,
    );
  });

  test(
    'keeps offline counters and revoking clears them without network',
    () async {
      await analytics.setEnabled(true);
      await analytics.record('download_click');
      transport.status = 503;
      expect((await analytics.flush()).deferred, isTrue);
      expect(await analytics.pending, 1);
      await analytics.setEnabled(false);
      expect(await analytics.pending, 0);
      await analytics.record('download_click');
      await analytics.flush();
      expect(transport.bodies, hasLength(1));
    },
  );

  test('drops malformed and expired local counters', () async {
    await analytics.setEnabled(true);
    await store.put('metricsQueue', '2026-12-01/page_view', {
      'date': '2026-12-01',
      'bucket': 'page_view',
      'count': 2,
    });
    await store.put('metricsQueue', 'bad', {
      'date': '2027-01-08',
      'bucket': 'page_view',
      'count': 2,
      'private': true,
    });
    for (final date in ['2027-01-01', '2027-01-09']) {
      await store.put('metricsQueue', '$date/page_view', {
        'date': date,
        'bucket': 'page_view',
        'count': 1,
      });
    }
    final report = await analytics.flush();
    expect(report.uploaded, 0);
    expect(await analytics.pending, 0);
    expect(transport.bodies, isEmpty);
  });

  test('startup and manual uploads share a single in-flight batch', () async {
    await analytics.setEnabled(true);
    await analytics.record('theme_preview');
    final started = Completer<void>();
    final finish = Completer<void>();
    transport.onPost = () {
      if (!started.isCompleted) started.complete();
      return finish.future;
    };
    final startup = analytics.flush();
    await started.future;
    final manual = AnalyticsService(
      store,
      transport,
      endpoint: analytics.endpoint,
      clock: analytics.now,
    ).flush();
    finish.complete();
    expect((await startup).uploaded, 1);
    expect((await manual).uploaded, 1);
    expect(transport.bodies, hasLength(1));
  });

  test('revoking in flight protects counters from a later opt-in', () async {
    await analytics.setEnabled(true);
    await analytics.record('deal_click');
    await analytics.record('theme_preview');
    transport.onPost = () async {
      transport.onPost = null;
      await analytics.setEnabled(false);
      await analytics.setEnabled(true);
      await analytics.record('deal_click');
    };
    final report = await analytics.flush();
    expect(transport.active?.isCancelled, isTrue);
    expect(transport.bodies, hasLength(1));
    expect(report.pending, 1);
    expect((await analytics.flush()).uploaded, 1);
    expect(transport.bodies.last['bucket'], 'deal_click');
  });

  test(
    'editing a preference cannot restore a stale consent snapshot',
    () async {
      final reader = ReaderModel(store, transport, const ReaderConfig());
      addTearDown(reader.dispose);
      await analytics.setEnabled(true);
      await reader.reload();
      await analytics.setEnabled(false);
      await reader.configure({'history': false});
      expect(await analytics.enabled, isFalse);
      expect(reader.settings.flag('analytics'), isFalse);
    },
  );

  test('never sends previously queued counters to a new recipient', () async {
    await analytics.setEnabled(true);
    await analytics.record('page_view');
    final replacement = AnalyticsService(
      store,
      transport,
      endpoint: Uri.parse('https://other.example'),
      clock: () => DateTime.utc(2027, 1, 8),
    );
    expect(await replacement.enabled, isFalse);
    final report = await replacement.flush();
    expect(report.pending, 0);
    expect(transport.bodies, isEmpty);
    expect((await store.get('settings', 'reader'))?.flag('analytics'), isFalse);
  });
}
