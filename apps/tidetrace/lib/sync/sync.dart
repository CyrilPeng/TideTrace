import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';

import '../core/edition.dart';
import '../core/network.dart';
import '../core/store.dart';
import '../core/values.dart';
import '../feeds/feed_uri.dart';

const _syncFile = 'tidetrace-sync.json';
const _sizeLimit = 4 * 1024 * 1024;
const _operationLimit = 10000;
const _equality = DeepCollectionEquality();
const _replayZone = #tidetraceSyncReplay;
const _syncBuckets = {'feeds', 'saved'};
const _backupBuckets = {'feeds', 'saved', 'later', 'settings'};
const _officialSpaces = {officialSpace, sampleSpace};
const _readerThemes = {'ocean', 'orchard', 'quiet', 'journal', 'desk'};
const _readerFields = {'theme', 'style', 'mode', 'brightness', 'compact'};

String _encodeDocument(String name, List<Json> rows, {int? revision}) {
  if (rows.length > _operationLimit) {
    throw UserProblem('$name超出数量限制');
  }
  final text = jsonEncode({
    'version': 1,
    'revision': ?revision,
    if (revision != null) 'operations': rows else 'entries': rows,
  });
  if (text.length > _sizeLimit || utf8.encode(text).length > _sizeLimit) {
    throw UserProblem('$name超出大小限制');
  }
  return text;
}

class SyncItem {
  const SyncItem({
    required this.bucket,
    required this.id,
    required this.title,
    required this.value,
    this.deleted = false,
  });

  final String bucket;
  final String id;
  final String title;
  final Json? value;
  final bool deleted;
}

class ConflictVersion {
  const ConflictVersion({
    required this.title,
    required this.deleted,
    required this.value,
    required this.op,
  });

  final String title;
  final bool deleted;
  final Json? value;
  final String op;
}

typedef SyncVersion = ConflictVersion;

class SyncConflict {
  const SyncConflict._(
    this.bucket,
    this.id,
    this.versions,
    this._fingerprint,
    this._heads,
  );

  final String bucket;
  final String id;
  final List<ConflictVersion> versions;
  final String _fingerprint;
  final List<String> _heads;
}

class SyncReport {
  const SyncReport({
    required this.pending,
    required this.conflicts,
    required this.skipped,
    required this.lastSuccess,
  });

  final int pending;
  final List<SyncConflict> conflicts;
  final int skipped;
  final DateTime? lastSuccess;
}

class SyncPreview {
  const SyncPreview._(
    this.directory,
    this.localOnly,
    this.remoteOnly,
    this.conflicts,
    this.skipped,
    this._session,
    this._localFingerprint,
    this._remoteFingerprint,
    this._generation,
  );

  final Uri directory;
  final List<SyncItem> localOnly;
  final List<SyncItem> remoteOnly;
  final List<SyncConflict> conflicts;
  final int skipped;
  final _Session _session;
  final String _localFingerprint;
  final String _remoteFingerprint;
  final int _generation;
}

class BackupFile {
  const BackupFile({
    required this.text,
    required this.count,
    required this.skipped,
  });

  final String text;
  final int count;
  final int skipped;
}

class BackupPreview {
  const BackupPreview._(
    this.additions,
    this.conflicts,
    this.unchanged,
    this.skipped,
    this._entries,
    this._fingerprint,
    this._gone,
  );

  final List<SyncItem> additions;
  final List<SyncItem> conflicts;
  final List<SyncItem> unchanged;
  final int skipped;
  final List<_BackupEntry> _entries;
  final String _fingerprint;
  final Map<String, Json?> _gone;
}

class _Operation {
  const _Operation({
    required this.op,
    required this.bucket,
    required this.id,
    required this.parents,
    required this.value,
    this.excluded = false,
  });

  final String op;
  final String bucket;
  final String id;
  final List<String> parents;
  final Json? value;
  final bool excluded;

  Json toJson() => {
    'op': op,
    'bucket': bucket,
    'id': id,
    'parents': parents,
    if (excluded) 'excluded': true else 'value': value,
  };
}

class _RemoteDocument {
  const _RemoteDocument({
    required this.present,
    required this.revision,
    required this.etag,
    required this.operations,
  });

  final bool present;
  final int revision;
  final String etag;
  final Map<String, _Operation> operations;

  String get fingerprint => present
      ? '$etag:${stableId(jsonEncode({
          'version': 1,
          'revision': revision,
          'operations': [for (final op in _sortedOperations) op.toJson()],
        }))}'
      : 'empty';

  List<_Operation> get _sortedOperations =>
      operations.values.toList()
        ..sort((left, right) => left.op.compareTo(right.op));

  String encode() => _encodeDocument('同步文件', [
    for (final operation in _sortedOperations) operation.toJson(),
  ], revision: revision);
}

class _Session {
  _Session(this.directory, this.file, this.headers, this.scope)
    : cancel = CancelToken();

  final Uri directory;
  final Uri file;
  final Map<String, String> headers;
  final String scope;
  final CancelToken cancel;
  bool confirmed = false;
  bool knownPresent = false;
  int knownRevision = 0;
  Set<String> knownOperations = {};
}

class _ItemState {
  const _ItemState(this.bucket, this.id, this.heads, this.value);

  final String bucket;
  final String id;
  final List<String> heads;
  final Json? value;

  Json toJson() => {'bucket': bucket, 'id': id, 'heads': heads, 'value': value};
}

class _Outcome {
  const _Outcome(
    this.bucket,
    this.id,
    this.heads,
    this.versions,
    this.excluded,
  );

  final String bucket;
  final String id;
  final List<String> heads;
  final List<ConflictVersion> versions;
  final bool excluded;

  bool get conflict => versions.length > 1;
  Json? get value => versions.isEmpty ? null : versions.single.value;
}

class _LocalSnapshot {
  const _LocalSnapshot(
    this.scope,
    this.raw,
    this.current,
    this.pending,
    this.states,
    this.conflicts,
    this.drafts,
    this.excluded,
    this.skipped,
    this.fingerprint,
  );

  final String scope;
  final Map<String, Map<String, Json>> raw;
  final Map<String, Json?> current;
  final Map<String, _Operation> pending;
  final Map<String, _ItemState> states;
  final Map<String, Json> conflicts;
  final List<_Operation> drafts;
  final Set<String> excluded;
  final int skipped;
  final String fingerprint;

  Map<String, _Operation> merge(_RemoteDocument remote) => {
    ...remote.operations,
    ...pending,
    for (final draft in drafts) draft.op: draft,
  };
}

class _BackupEntry {
  const _BackupEntry(this.bucket, this.id, this.value);

  final String bucket;
  final String id;
  final Json value;

  Json toJson() => {'bucket': bucket, 'id': id, 'value': value};
}

class SyncEngine {
  SyncEngine(this._store, this._transport);

  final LocalStore _store;
  final Transport _transport;
  _Session? _session;
  int _generation = 0;

  Future<String> _activeScope() async {
    final active = await _store.get('sync/state', 'active');
    return active?.require('scope') ?? 'sync';
  }

  Future<void> track(Iterable<Mutation> updates) async {
    if (Zone.current[_replayZone] == true) return;
    final changes = updates.toList();
    final latest = <String, Mutation>{};
    for (final change in changes) {
      if (_syncBuckets.contains(change.bucket)) {
        latest[_key(change.bucket, change.id)] = change;
      }
    }
    if (latest.isEmpty) return;
    final scope = await _activeScope();
    final pending = await _pendingOperations(scope);
    final pendingOutcomes = _outcomes(pending.values);
    final states = await _itemStates(scope);
    final operations = <_Operation>[];
    for (final change in latest.values) {
      final key = _key(change.bucket, change.id);
      final Json? projected;
      if (change.value == null) {
        projected = null;
      } else {
        projected = _projection(change.bucket, change.id, change.value);
        if (projected == null) continue;
      }
      final localPending = pendingOutcomes[key];
      final prior = states[key];
      final parents = localPending == null || localPending.conflict
          ? prior?.heads ?? const <String>[]
          : localPending.heads;
      final previousValue = localPending == null || localPending.conflict
          ? prior?.value
          : localPending.value;
      final hadPrevious = localPending != null || prior != null;
      if (hadPrevious && _equality.equals(previousValue, projected)) continue;
      operations.add(
        _Operation(
          op: freshId(),
          bucket: change.bucket,
          id: change.id,
          parents: List.unmodifiable(parents),
          value: projected,
        ),
      );
    }
    if (operations.isEmpty) return;
    await _store.apply([
      for (final operation in operations)
        Mutation('$scope/pending', operation.op, operation.toJson()),
    ]);
  }

  Future<SyncPreview> connect(
    Uri directory, {
    String? username,
    String? password,
  }) async {
    disconnect();
    if ((username == null) != (password == null)) {
      throw const UserProblem('请同时提供 WebDAV 用户名和密码');
    }
    final normalized = _syncDirectory(directory);
    final headers = <String, String>{};
    if (username != null) {
      headers['Authorization'] =
          'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    }
    final file = _syncFileUri(normalized);
    final identity = stableId(jsonEncode([file.toString(), username ?? '']));
    final session = _Session(
      normalized,
      file,
      Map.unmodifiable(headers),
      'sync/$identity',
    );
    _session = session;
    try {
      final saved = await _store.get('${session.scope}/state', 'session');
      _ensureActive(session);
      if (saved != null) {
        session
          ..knownPresent = saved.flag('present')
          ..knownRevision = saved.integer('revision')
          ..knownOperations = saved.strings('operations').toSet();
      }
      return await _preview(session);
    } catch (_) {
      if (identical(_session, session)) {
        disconnect();
      }
      rethrow;
    }
  }

  Future<SyncPreview> preview() async {
    final session = _requireSession();
    session.confirmed = false;
    return _preview(session);
  }

  Future<SyncPreview> _preview(_Session session) async {
    final remote = await _fetch(session);
    final local = await _localSnapshot(session, remote);
    final merged = local.merge(remote);
    final remoteOutcomes = _outcomes(remote.operations.values);
    final outcomes = _outcomes(merged.values);
    final localOnly = <SyncItem>[];
    final remoteOnly = <SyncItem>[];
    final conflicts = <SyncConflict>[];
    var skipped = local.skipped;
    for (final entry in outcomes.entries) {
      final key = entry.key;
      final outcome = entry.value;
      if (outcome.excluded) {
        skipped++;
        continue;
      }
      if (outcome.conflict) {
        conflicts.add(_publicConflict(outcome));
        continue;
      }
      final remoteOutcome = remoteOutcomes[key];
      final remoteValue = remoteOutcome == null || remoteOutcome.conflict
          ? null
          : remoteOutcome.value;
      final localContribution = local.current.containsKey(key);
      if (!_equality.equals(remoteValue, outcome.value)) {
        if (localContribution) {
          localOnly.add(_publicItem(outcome.bucket, outcome.id, outcome.value));
        } else if (outcome.value != null) {
          remoteOnly.add(
            _publicItem(outcome.bucket, outcome.id, outcome.value),
          );
        }
      } else if (remoteValue != null &&
          local.current[key] == null &&
          !localContribution) {
        remoteOnly.add(_publicItem(outcome.bucket, outcome.id, outcome.value));
      }
    }
    return SyncPreview._(
      session.directory,
      List.unmodifiable(localOnly),
      List.unmodifiable(remoteOnly),
      List.unmodifiable(conflicts),
      skipped,
      session,
      local.fingerprint,
      remote.fingerprint,
      _generation,
    );
  }

  Future<SyncReport> confirm(SyncPreview preview) async {
    final session = _requireSession();
    if (!identical(preview._session, session) ||
        preview._generation != _generation) {
      throw const UserProblem('同步预览已失效，请重新预览');
    }
    return _runSync(session, preview: preview);
  }

  Future<SyncReport> sync() async {
    final session = _requireSession();
    if (!session.confirmed || await _activeScope() != session.scope) {
      throw const UserProblem('请先连接并确认同步目录');
    }
    return _runSync(session);
  }

  Future<SyncReport> _runSync(_Session session, {SyncPreview? preview}) async {
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final current = await _fetch(session);
        final merge = await _applyMerge(
          session,
          current,
          attempt == 0 ? preview : null,
        );
        _ensureActive(session);
        session.confirmed = true;
        if (merge.body == null) {
          await _acknowledge(session, current);
          return status();
        }
        final response = await _transport.fetch(
          session.file,
          method: 'PUT',
          headers: {
            ...session.headers,
            if (current.present)
              'If-Match': current.etag
            else
              'If-None-Match': '*',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: merge.body,
          limit: _sizeLimit,
          cancel: session.cancel,
        );
        _ensureActive(session);
        if (response.status == 412) {
          if (attempt < 3) continue;
          throw const UserProblem('远端版本持续变化，请重试');
        }
        if (response.status < 200 || response.status >= 300) {
          response.ensureOk();
          throw const UserProblem('远端写入状态无效，请重试');
        }
        final verified = await _fetch(session);
        if (merge.missing.any((op) => !verified.operations.containsKey(op))) {
          throw const UserProblem('远端保存尚未确认，请重试');
        }
        await _acknowledge(session, verified);
        return status();
      }
      throw const UserProblem('远端版本持续变化，请重试');
    } on UserProblem {
      rethrow;
    } on FormatException {
      throw const UserProblem('同步结果尚未确认，请重试');
    } on DioException {
      throw const UserProblem('无法连接 WebDAV，请稍后重试');
    } catch (_) {
      throw const UserProblem('同步未完成，请重试');
    }
  }

  Future<SyncReport> status() async {
    final scope = await _activeScope();
    final pending = await _store.list('$scope/pending');
    final conflicts = await _store.list('$scope/conflicts');
    final saved = await _store.get('$scope/state', 'session');
    var skipped = saved?.integer('remoteSkipped') ?? 0;
    for (final bucket in _syncBuckets) {
      for (final entry in (await _store.list(bucket)).entries) {
        if (_projection(bucket, entry.key, entry.value) == null) skipped++;
      }
    }
    final parsed = <SyncConflict>[];
    for (final data in conflicts.values) {
      parsed.add(_readConflict(data));
    }
    parsed.sort(
      (left, right) =>
          _key(left.bucket, left.id).compareTo(_key(right.bucket, right.id)),
    );
    return SyncReport(
      pending: pending.length,
      conflicts: List.unmodifiable(parsed),
      skipped: skipped,
      lastSuccess: saved?.time('lastSuccess'),
    );
  }

  Future<void> resolve(SyncConflict conflict, String op) async {
    final scope = await _activeScope();
    final session = _session;
    if (session != null && (!session.confirmed || session.scope != scope)) {
      throw const UserProblem('请先确认同步目录');
    }
    final key = _key(conflict.bucket, conflict.id);
    final current = await _store.get('$scope/conflicts', stableId(key));
    if (current == null ||
        current.str('fingerprint') != conflict._fingerprint) {
      throw const UserProblem('冲突已变化，请重新选择');
    }
    final latest = _readConflict(current);
    final selected = latest.versions
        .where((version) => version.op == op)
        .firstOrNull;
    if (selected == null || !_equality.equals(latest._heads, conflict._heads)) {
      throw const UserProblem('冲突已变化，请重新选择');
    }
    final operation = _Operation(
      op: freshId(),
      bucket: conflict.bucket,
      id: conflict.id,
      parents: latest._heads,
      value: selected.value,
    );
    await runZoned(() async {
      await _store.transaction(() async {
        final raw = await _store.get(conflict.bucket, conflict.id);
        final changes = <Mutation>[
          Mutation('$scope/pending', operation.op, operation.toJson()),
          Mutation.remove('$scope/conflicts', stableId(key)),
          Mutation(
            '$scope/items',
            stableId(key),
            _ItemState(
              conflict.bucket,
              conflict.id,
              latest._heads,
              selected.value,
            ).toJson(),
          ),
        ];
        if (selected.value == null) {
          if (raw != null) {
            changes.add(Mutation.remove(conflict.bucket, conflict.id));
          }
        } else {
          final selectedValue = selected.value!;
          final restored = await _restoredValue(
            conflict.bucket,
            conflict.id,
            selectedValue,
            raw,
          );
          if (!_equality.equals(
            _projection(conflict.bucket, conflict.id, raw),
            selected.value,
          )) {
            changes.add(Mutation(conflict.bucket, conflict.id, restored));
          }
        }
        await _store.apply(changes);
      });
    }, zoneValues: {_replayZone: true});
  }

  void disconnect() {
    final session = _session;
    _session = null;
    _generation++;
    session?.cancel.cancel('同步已断开');
  }

  Future<BackupFile> backup() async {
    final entries = <_BackupEntry>[];
    var skipped = 0;
    for (final bucket in ['feeds', 'saved', 'later']) {
      final rows = await _store.list(bucket);
      for (final row in rows.entries) {
        final value = _projection(bucket, row.key, row.value);
        if (value == null) {
          skipped++;
        } else {
          entries.add(_BackupEntry(bucket, row.key, value));
        }
      }
    }
    final settings = await _store.get('settings', 'reader');
    final preference = _readerPreference(settings);
    if (settings != null && preference == null) {
      skipped++;
    } else if (preference != null && preference.isNotEmpty) {
      entries.add(_BackupEntry('settings', 'reader', preference));
    }
    entries.sort(
      (left, right) =>
          _key(left.bucket, left.id).compareTo(_key(right.bucket, right.id)),
    );
    return BackupFile(
      text: _encodeDocument('备份文件', [
        for (final entry in entries) entry.toJson(),
      ]),
      count: entries.length,
      skipped: skipped,
    );
  }

  Future<BackupPreview> previewBackup(String text) async {
    try {
      if (text.length > _sizeLimit || utf8.encode(text).length > _sizeLimit) {
        throw const FormatException('备份文件超出大小限制');
      }
      final data = readObject(text, limit: _sizeLimit);
      _onlyKeys(data, {'version', 'entries'}, '备份');
      if (data['version'] != 1 || data['version'] is! int) {
        throw const FormatException('暂不支持此版本的备份');
      }
      final rows = data['entries'];
      if (rows is! List || rows.length > _operationLimit) {
        throw const FormatException('备份条目无效或超出数量限制');
      }
      final entries = <_BackupEntry>[];
      final seen = <String>{};
      var skipped = 0;
      for (final row in rows) {
        final item = jsonObject(row, '备份条目');
        _onlyKeys(item, {'bucket', 'id', 'value'}, '备份条目');
        final bucket = item.require('bucket', limit: 32);
        final id = item.require('id', limit: 256);
        if (!_backupBuckets.contains(bucket) ||
            (bucket == 'settings' && id != 'reader') ||
            (bucket != 'settings' && bucket != 'feeds' && !id.contains(':')) ||
            !seen.add(_key(bucket, id))) {
          throw const FormatException('备份包含无效、越权或重复条目');
        }
        final value = bucket == 'settings'
            ? _readerPreference(item['value'], strict: true)
            : _projection(bucket, id, item['value'], strict: true);
        if (value == null) {
          skipped++;
          continue;
        }
        entries.add(_BackupEntry(bucket, id, value));
      }
      final additions = <SyncItem>[];
      final conflicts = <SyncItem>[];
      final unchanged = <SyncItem>[];
      final gone = <String, Json?>{};
      final kept = <_BackupEntry>[];
      for (final entry in entries) {
        if (entry.bucket == 'saved' || entry.bucket == 'later') {
          final goneKey = _goneKey(entry.id, entry.value);
          if (goneKey != null) {
            final removed = await _store.get(goneKey.$1, goneKey.$2);
            gone[_key(goneKey.$1, goneKey.$2)] = removed;
            if (removed != null && entry.value.flag('gone') != true) {
              skipped++;
              continue;
            }
          }
        }
        kept.add(entry);
        final raw = await _store.get(entry.bucket, entry.id);
        final current = entry.bucket == 'settings'
            ? _readerPreference(raw)
            : _projection(entry.bucket, entry.id, raw);
        final item = _publicItem(entry.bucket, entry.id, entry.value);
        if (raw == null) {
          additions.add(item);
        } else if (_equality.equals(current, entry.value)) {
          unchanged.add(item);
        } else {
          conflicts.add(item);
        }
      }
      return BackupPreview._(
        List.unmodifiable(additions),
        List.unmodifiable(conflicts),
        List.unmodifiable(unchanged),
        skipped,
        List.unmodifiable(kept),
        await _backupFingerprint(),
        gone,
      );
    } on UserProblem {
      rethrow;
    } on FormatException catch (error) {
      throw UserProblem(publicError(error));
    } on ArgumentError {
      throw const UserProblem('无法解析备份，请检查文件格式');
    }
  }

  Future<int> restore(
    BackupPreview preview, {
    bool replaceConflicts = false,
  }) async {
    if (preview._fingerprint != await _backupFingerprint()) {
      throw const UserProblem('备份预览已失效，请重新预览');
    }
    final replace = {
      for (final item in preview.conflicts) _key(item.bucket, item.id),
    };
    final selected = [
      ...preview.additions,
      if (replaceConflicts) ...preview.conflicts,
    ].map((item) => _key(item.bucket, item.id)).toSet();
    final changes = <Mutation>[];
    for (final entry in preview._entries) {
      final key = _key(entry.bucket, entry.id);
      if (!selected.contains(key)) continue;
      if (replace.contains(key) && !replaceConflicts) continue;
      final raw = await _store.get(entry.bucket, entry.id);
      if (entry.bucket == 'saved' || entry.bucket == 'later') {
        final goneKey = _goneKey(entry.id, entry.value);
        if (goneKey != null) {
          final oldGone = preview._gone[_key(goneKey.$1, goneKey.$2)];
          final currentGone = await _store.get(goneKey.$1, goneKey.$2);
          if (!_equality.equals(oldGone, currentGone)) {
            throw const UserProblem('撤回状态已变化，请重新预览备份');
          }
        }
      }
      final value = entry.bucket == 'settings'
          ? {...?raw, ...entry.value}
          : await _restoredValue(entry.bucket, entry.id, entry.value, raw);
      changes.add(Mutation(entry.bucket, entry.id, value));
    }
    if (changes.isNotEmpty) {
      await runZoned(
        () => _store.apply(changes),
        zoneValues: {_replayZone: true},
      );
    }
    _generation++;
    _session?.confirmed = false;
    return changes.length;
  }

  _Session _requireSession() {
    final session = _session;
    if (session == null || session.cancel.isCancelled) {
      throw const UserProblem('请先连接 WebDAV 目录');
    }
    return session;
  }

  void _ensureActive(_Session session) {
    if (!identical(_session, session) || session.cancel.isCancelled) {
      throw const UserProblem('同步已断开');
    }
  }

  Future<_RemoteDocument> _fetch(_Session session) async {
    final response = await _transport.fetch(
      session.file,
      headers: session.headers,
      limit: _sizeLimit,
      cancel: session.cancel,
    );
    _ensureActive(session);
    if (response.status == 404) {
      if (session.knownPresent) {
        throw const UserProblem('远端文件丢失或版本回退，请检查后重试');
      }
      return const _RemoteDocument(
        present: false,
        revision: 0,
        etag: '',
        operations: {},
      );
    }
    if (response.status != 200) {
      if (response.status >= 200 && response.status < 300) {
        throw const UserProblem('远端读取状态无效，请重试');
      }
      response.ensureOk();
    }
    final etag = _header(response.headers, 'etag');
    if (etag == null || !RegExp(r'^"[^"\r\n]+"$').hasMatch(etag)) {
      throw const UserProblem('WebDAV 必须提供强 ETag 版本标识');
    }
    try {
      if (response.bytes.length > _sizeLimit) {
        throw const FormatException('同步文件超出大小限制');
      }
      final data = readObject(utf8.decode(response.bytes), limit: _sizeLimit);
      _onlyKeys(data, {'version', 'revision', 'operations'}, '同步文件');
      if (data['version'] != 1 || data['version'] is! int) {
        throw const FormatException('暂不支持此版本的同步文件');
      }
      final revision = data.positive('revision');
      final rows = data['operations'];
      if (rows is! List || rows.length > _operationLimit) {
        throw const FormatException('同步操作无效或超出数量限制');
      }
      final operations = <String, _Operation>{};
      for (final row in rows) {
        final operation = _readOperation(jsonObject(row, '同步操作'));
        if (!operations.containsKey(operation.op)) {
          operations[operation.op] = operation;
        } else {
          throw const FormatException('同步操作标识重复');
        }
      }
      _validateParents(operations);
      _outcomes(operations.values);
      if (session.knownOperations.any((op) => !operations.containsKey(op)) ||
          revision < session.knownRevision) {
        throw const UserProblem('远端内容或版本回退，请检查后重试');
      }
      return _RemoteDocument(
        present: true,
        revision: revision,
        etag: etag,
        operations: operations,
      );
    } on UserProblem {
      rethrow;
    } on FormatException catch (error) {
      throw UserProblem(publicError(error));
    }
  }

  static void _validateParents(Map<String, _Operation> operations) {
    for (final operation in operations.values) {
      for (final parent in operation.parents) {
        final prior = operations[parent];
        if (prior == null ||
            prior.bucket != operation.bucket ||
            prior.id != operation.id) {
          throw const FormatException('同步操作依据缺失或归属不一致');
        }
      }
    }
  }

  Future<String> _snapshotScope(
    _Session session,
    _RemoteDocument remote,
  ) async {
    final scope = session.scope;
    if (session.confirmed || session.knownPresent) return scope;
    final legacy = await _store.get('sync/state', 'session');
    if (legacy == null) {
      if (await _activeScope() == 'sync' &&
          (await _store.ids('sync/items')).isEmpty) {
        return 'sync';
      }
      return scope;
    }
    final previous = Uri.tryParse(legacy.str('directory'));
    final known = legacy.strings('operations');
    if (previous == null ||
        _syncFileUri(previous) != session.file ||
        !known.any(remote.operations.containsKey) ||
        await _store.get('$scope/state', 'session') != null ||
        (await _store.ids('$scope/items')).isNotEmpty) {
      return scope;
    }
    if (!known.every(remote.operations.containsKey) ||
        remote.revision < legacy.integer('revision')) {
      throw const UserProblem('远端内容或版本回退，请检查后重试');
    }
    return 'sync';
  }

  Future<void> _adoptLegacy(String scope) async {
    final changes = <Mutation>[];
    for (final bucket in ['pending', 'items', 'conflicts', 'state']) {
      final rows = await _store.list('sync/$bucket');
      for (final row in rows.entries) {
        if (bucket == 'state' && row.key != 'session') continue;
        changes.add(Mutation('$scope/$bucket', row.key, row.value));
        changes.add(Mutation.remove('sync/$bucket', row.key));
      }
    }
    if (changes.isNotEmpty) await _store.apply(changes);
  }

  Future<({String? body, Set<String> missing})> _applyMerge(
    _Session session,
    _RemoteDocument remote,
    SyncPreview? preview,
  ) async {
    _ensureActive(session);
    return runZoned(() {
      return _store.transaction(() async {
        final scope = session.scope;
        final active = await _activeScope();
        if (preview == null && (!session.confirmed || active != scope)) {
          throw const UserProblem('请先连接并确认同步目录');
        }
        final local = await _localSnapshot(session, remote);
        if (preview != null &&
            (preview._generation != _generation ||
                preview._remoteFingerprint != remote.fingerprint ||
                preview._localFingerprint != local.fingerprint)) {
          throw const UserProblem('同步预览已变化，请重新预览');
        }
        final merged = local.merge(remote);
        final missing = merged.keys.toSet()..removeAll(remote.operations.keys);
        String? body;
        if (missing.isNotEmpty) {
          _validateParents(merged);
          body = _RemoteDocument(
            present: true,
            revision: remote.revision + 1,
            etag: '',
            operations: merged,
          ).encode();
        }
        final outcomes = _outcomes(merged.values);
        if (local.scope != scope) await _adoptLegacy(scope);
        final changes = <Mutation>[
          if (active != scope)
            Mutation('sync/state', 'active', {'scope': scope}),
          for (final draft in local.drafts)
            Mutation('$scope/pending', draft.op, draft.toJson()),
        ];
        for (final entry in outcomes.entries) {
          final key = entry.key;
          final outcome = entry.value;
          if (outcome.excluded || local.excluded.contains(key)) continue;
          final oldConflict = local.conflicts[key];
          final raw = local.raw[outcome.bucket]?[outcome.id];
          var selected = outcome.conflict ? null : outcome.value;
          if (outcome.conflict) {
            final current = local.current[key];
            final matching = outcome.versions
                .where((version) => _equality.equals(version.value, current))
                .firstOrNull;
            selected =
                matching?.value ??
                outcome.versions
                    .firstWhere(
                      (version) => !version.deleted,
                      orElse: () => outcome.versions.first,
                    )
                    .value;
            final conflict = _conflictData(outcome);
            if (!_equality.equals(oldConflict, conflict)) {
              changes.add(
                Mutation('$scope/conflicts', stableId(key), conflict),
              );
            }
          } else if (oldConflict != null) {
            changes.add(Mutation.remove('$scope/conflicts', stableId(key)));
          }
          final previous = local.states[key];
          if (previous == null ||
              !_equality.equals(previous.heads, outcome.heads) ||
              !_equality.equals(previous.value, selected)) {
            changes.add(
              Mutation(
                '$scope/items',
                stableId(key),
                _ItemState(
                  outcome.bucket,
                  outcome.id,
                  outcome.heads,
                  selected,
                ).toJson(),
              ),
            );
          }
          if (!_equality.equals(local.current[key], selected) ||
              (raw != null) != (selected != null)) {
            if (selected == null) {
              if (raw != null) {
                changes.add(Mutation.remove(outcome.bucket, outcome.id));
              }
            } else {
              changes.add(
                Mutation(
                  outcome.bucket,
                  outcome.id,
                  await _restoredValue(
                    outcome.bucket,
                    outcome.id,
                    selected,
                    raw,
                  ),
                ),
              );
            }
          }
        }
        if (changes.isNotEmpty) await _store.apply(changes);
        _ensureActive(session);
        return (body: body, missing: missing);
      });
    }, zoneValues: {_replayZone: true});
  }

  Future<void> _acknowledge(_Session session, _RemoteDocument remote) async {
    _ensureActive(session);
    session
      ..knownPresent = remote.present
      ..knownRevision = remote.revision
      ..knownOperations = remote.operations.keys.toSet();
    final scope = session.scope;
    final pending = await _pendingOperations(scope);
    final now = DateTime.now().toUtc();
    final changes = <Mutation>[
      for (final operation in pending.values)
        if (remote.operations.containsKey(operation.op))
          Mutation.remove('$scope/pending', operation.op),
      Mutation('$scope/state', 'session', {
        'directory': session.directory.toString(),
        'present': remote.present,
        'revision': remote.revision,
        'operations': remote.operations.keys.toList()..sort(),
        'lastSuccess': stamp(now),
        'remoteSkipped': _remoteSkipped(remote),
      }),
    ];
    await _store.apply(changes);
  }

  Future<_LocalSnapshot> _localSnapshot(
    _Session session,
    _RemoteDocument remote,
  ) async {
    final scope = await _snapshotScope(session, remote);
    final remoteOperations = remote.operations;
    final raw = <String, Map<String, Json>>{
      'feeds': await _store.list('feeds'),
      'saved': await _store.list('saved'),
    };
    final pending = await _pendingOperations(scope);
    final states = await _itemStates(scope);
    final conflicts = <String, Json>{
      for (final entry in (await _store.list('$scope/conflicts')).entries)
        _key(entry.value.require('bucket'), entry.value.require('id')):
            entry.value,
    };
    final current = <String, Json?>{};
    final excluded = <String>{};
    var skipped = 0;
    for (final bucket in _syncBuckets) {
      for (final entry in raw[bucket]!.entries) {
        final key = _key(bucket, entry.key);
        final value = _projection(bucket, entry.key, entry.value);
        current[key] = value;
        if (value == null) {
          excluded.add(key);
          skipped++;
        }
      }
    }
    for (final operation in pending.values) {
      current.putIfAbsent(_key(operation.bucket, operation.id), () => null);
    }
    for (final state in states.values) {
      current.putIfAbsent(_key(state.bucket, state.id), () => null);
    }
    final remoteOutcomes = _outcomes(remoteOperations.values);
    final pendingOutcomes = _outcomes(pending.values);
    final drafts = <_Operation>[];
    for (final entry in current.entries) {
      final key = entry.key;
      if (excluded.contains(key)) continue;
      final parts = _splitKey(key);
      final pendingOutcome = pendingOutcomes[key];
      if (pendingOutcome != null) {
        if (!pendingOutcome.conflict &&
            !_equality.equals(pendingOutcome.value, entry.value)) {
          drafts.add(
            _Operation(
              op: freshId(),
              bucket: parts.$1,
              id: parts.$2,
              parents: pendingOutcome.heads,
              value: entry.value,
            ),
          );
        }
        continue;
      }
      final state = states[key];
      if (state != null) {
        if (!_equality.equals(state.value, entry.value)) {
          drafts.add(
            _Operation(
              op: freshId(),
              bucket: parts.$1,
              id: parts.$2,
              parents: state.heads,
              value: entry.value,
            ),
          );
        }
        continue;
      }
      if (entry.value == null) continue;
      final remoteOutcome = remoteOutcomes[key];
      final alreadyRemote = remoteOperations.values.any(
        (operation) =>
            _key(operation.bucket, operation.id) == key &&
            !operation.excluded &&
            _equality.equals(operation.value, entry.value),
      );
      if (alreadyRemote ||
          (remoteOutcome != null &&
              !remoteOutcome.conflict &&
              _equality.equals(remoteOutcome.value, entry.value))) {
        continue;
      }
      drafts.add(
        _Operation(
          op: freshId(),
          bucket: parts.$1,
          id: parts.$2,
          parents: const [],
          value: entry.value,
        ),
      );
    }
    final fingerprint = stableId(
      jsonEncode({
        'scope': scope,
        'raw': {
          for (final bucket in _syncBuckets.toList()..sort())
            bucket: {
              for (final id in raw[bucket]!.keys.toList()..sort())
                id: raw[bucket]![id],
            },
        },
        'pending': [
          for (final operation
              in pending.values.toList()
                ..sort((left, right) => left.op.compareTo(right.op)))
            operation.toJson(),
        ],
      }),
    );
    return _LocalSnapshot(
      scope,
      raw,
      current,
      pending,
      states,
      conflicts,
      drafts,
      excluded,
      skipped,
      fingerprint,
    );
  }

  Future<Map<String, _Operation>> _pendingOperations(String scope) async {
    final rows = await _store.list('$scope/pending');
    return {
      for (final row in rows.entries)
        row.key: _readOperation(row.value, internal: true),
    };
  }

  Future<Map<String, _ItemState>> _itemStates(String scope) async {
    final rows = await _store.list('$scope/items');
    return {
      for (final row in rows.entries)
        _key(row.value.require('bucket'), row.value.require('id')): _ItemState(
          row.value.require('bucket'),
          row.value.require('id'),
          List.unmodifiable(row.value.strings('heads')),
          row.value['value'] is Json ? row.value['value'] as Json : null,
        ),
    };
  }

  Future<Json> _restoredValue(
    String bucket,
    String id,
    Json projected,
    Json? raw,
  ) async {
    if ((bucket == 'saved' || bucket == 'later') && !projected.flag('gone')) {
      final goneKey = _goneKey(id, projected);
      if (goneKey != null) {
        final removed = await _store.get(goneKey.$1, goneKey.$2);
        if (removed != null) {
          return {'gone': true, 'reason': removed.str('reason', '来源已撤回此内容')};
        }
      }
      final space = projected.str('space');
      if (_officialSpaces.contains(space)) {
        for (final source in ['articles', 'offline']) {
          final known = await _store.get(source, id);
          if (known != null) {
            final story = Story.restore(known);
            if (story.key == id) {
              return {
                ...?raw,
                ...projected,
                'space': story.space,
                'card': story.metadata.card,
              };
            }
          }
        }
      }
    }
    if (raw == null) return {...projected};
    if (bucket == 'settings') return {...raw, ...projected};
    final merged = <String, dynamic>{...raw, ...projected};
    if ((bucket == 'saved' || bucket == 'later') &&
        raw['card'] is Json &&
        projected['card'] is Json) {
      merged['card'] = {...raw.record('card'), ...projected.record('card')};
    }
    return merged;
  }

  Future<String> _backupFingerprint() async {
    final data = <String, dynamic>{};
    for (final bucket in ['feeds', 'saved', 'later']) {
      final rows = await _store.list(bucket);
      data[bucket] = {
        for (final id in rows.keys.toList()..sort()) id: rows[id],
      };
    }
    data['settings'] = await _store.get('settings', 'reader');
    return stableId(jsonEncode(data));
  }

  static int _remoteSkipped(_RemoteDocument remote) {
    final outcomes = _outcomes(remote.operations.values);
    return outcomes.values.where((outcome) => outcome.excluded).length;
  }

  static Map<String, _Outcome> _outcomes(Iterable<_Operation> operations) {
    final groups = <String, List<_Operation>>{};
    for (final operation in operations) {
      groups
          .putIfAbsent(_key(operation.bucket, operation.id), () => [])
          .add(operation);
    }
    final results = <String, _Outcome>{};
    for (final group in groups.entries) {
      final byId = {
        for (final operation in group.value) operation.op: operation,
      };
      final covered = <String>{};
      for (final operation in group.value) {
        final stack = [...operation.parents];
        final visited = <String>{};
        while (stack.isNotEmpty) {
          final parent = stack.removeLast();
          if (!visited.add(parent) || !byId.containsKey(parent)) continue;
          covered.add(parent);
          stack.addAll(byId[parent]!.parents);
        }
      }
      final heads =
          group.value
              .where((operation) => !covered.contains(operation.op))
              .toList()
            ..sort((left, right) => left.op.compareTo(right.op));
      if (heads.isEmpty) {
        throw const FormatException('同步操作存在循环依赖');
      }
      final first = heads.first;
      if (heads.any((operation) => operation.excluded)) {
        results[group.key] = _Outcome(
          first.bucket,
          first.id,
          List.unmodifiable(heads.map((operation) => operation.op)),
          const [],
          true,
        );
        continue;
      }
      final versions = <ConflictVersion>[];
      for (final operation in heads) {
        if (versions.any(
          (version) => _equality.equals(version.value, operation.value),
        )) {
          continue;
        }
        versions.add(
          ConflictVersion(
            title: _title(operation.bucket, operation.id, operation.value),
            deleted: operation.value == null,
            value: operation.value,
            op: operation.op,
          ),
        );
      }
      results[group.key] = _Outcome(
        first.bucket,
        first.id,
        List.unmodifiable(heads.map((operation) => operation.op)),
        List.unmodifiable(versions),
        false,
      );
    }
    return results;
  }

  static SyncConflict _publicConflict(_Outcome outcome) {
    final data = _conflictData(outcome);
    return SyncConflict._(
      outcome.bucket,
      outcome.id,
      outcome.versions,
      data.str('fingerprint'),
      outcome.heads,
    );
  }

  static SyncConflict _readConflict(Json data) {
    final versions = data.objects('versions', required: true).map((version) {
      _onlyKeys(version, {'title', 'deleted', 'value', 'op'}, '冲突版本');
      return ConflictVersion(
        title: version.require('title'),
        deleted: version.flag('deleted'),
        value: version['value'] is Json ? version['value'] as Json : null,
        op: version.require('op'),
      );
    }).toList();
    return SyncConflict._(
      data.require('bucket'),
      data.require('id'),
      List.unmodifiable(versions),
      data.require('fingerprint'),
      List.unmodifiable(data.strings('heads')),
    );
  }

  static Json _conflictData(_Outcome outcome) {
    final data = <String, dynamic>{
      'bucket': outcome.bucket,
      'id': outcome.id,
      'heads': outcome.heads,
      'versions': [
        for (final version in outcome.versions)
          {
            'title': version.title,
            'deleted': version.deleted,
            'value': version.value,
            'op': version.op,
          },
      ],
    };
    data['fingerprint'] = stableId(jsonEncode(data));
    return data;
  }

  static SyncItem _publicItem(String bucket, String id, Json? value) =>
      SyncItem(
        bucket: bucket,
        id: id,
        title: _title(bucket, id, value),
        value: value,
        deleted: value == null,
      );
}

Uri _syncDirectory(Uri value) {
  if (value.hasQuery || value.hasFragment) {
    throw const UserProblem('WebDAV 目录不能包含查询或片段');
  }
  requireWeb(value.toString());
  return value;
}

Uri _syncFileUri(Uri directory) {
  final path = directory.path.endsWith('/')
      ? directory.path
      : '${directory.path}/';
  return directory.replace(path: path).resolve(_syncFile);
}

String? _header(Map<String, String> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  return null;
}

String _key(String bucket, String id) => '$bucket\n$id';

(String, String) _splitKey(String key) {
  final index = key.indexOf('\n');
  return (key.substring(0, index), key.substring(index + 1));
}

void _onlyKeys(Json data, Set<String> allowed, String name) {
  if (data.keys.any((key) => !allowed.contains(key))) {
    throw FormatException('$name包含不允许的字段');
  }
}

_Operation _readOperation(Json data, {bool internal = false}) {
  _onlyKeys(data, {
    'op',
    'bucket',
    'id',
    'parents',
    'value',
    'excluded',
  }, '同步操作');
  final op = identifier(data.require('op'));
  final bucket = data.require('bucket', limit: 32);
  final id = data.require('id', limit: 256);
  if (!_syncBuckets.contains(bucket) || data['parents'] is! List) {
    throw const FormatException('同步操作范围无效');
  }
  final parents = data['parents'] as List;
  if (parents.length > _operationLimit ||
      parents.any((parent) => parent is! String)) {
    throw const FormatException('同步操作依据无效');
  }
  for (final parent in parents) {
    identifier(parent as String);
  }
  if (parents.toSet().length != parents.length || parents.contains(op)) {
    throw const FormatException('同步操作依据重复或循环');
  }
  final excluded = data.flag('excluded');
  if (data.containsKey('excluded') && data['excluded'] is! bool) {
    throw const FormatException('同步排除标记无效');
  }
  if (excluded && data.containsKey('value') ||
      !excluded && !data.containsKey('value')) {
    throw const FormatException('同步操作内容无效');
  }
  if (excluded) {
    _validateItemId(bucket, id);
  }
  final value = excluded || data['value'] == null
      ? null
      : _projection(bucket, id, data['value'], strict: true);
  return _Operation(
    op: op,
    bucket: bucket,
    id: id,
    parents: List.unmodifiable(parents.cast<String>()),
    value: value,
    excluded: excluded || (data['value'] != null && value == null),
  );
}

Json? _projection(
  String bucket,
  String id,
  Object? input, {
  bool strict = false,
}) {
  if (input == null) return null;
  try {
    final data = jsonObject(input);
    if (bucket == 'feeds') return _feedProjection(id, data, strict);
    if (bucket == 'saved' || bucket == 'later') {
      return _bookmarkProjection(id, data, strict);
    }
    throw const FormatException('同步范围不包含此数据');
  } on FormatException {
    if (strict) rethrow;
    return null;
  } on ArgumentError {
    if (strict) rethrow;
    return null;
  }
}

Json? _feedProjection(String id, Json data, bool strict) {
  if (strict) _onlyKeys(data, {'url', 'title', 'groups', 'at'}, '订阅');
  final uri = normalizeFeedUri(data.require('url', limit: 8192));
  if (hasPrivateParameters(uri)) return null;
  if (id != 'feed-${stableId(uri.toString())}') {
    throw const FormatException('订阅标识与规范地址不匹配');
  }
  final title = data.require('title', limit: 512).trim();
  if (title.isEmpty) throw const FormatException('订阅标题无效');
  if (strict && data['groups'] is! List) {
    throw const FormatException('订阅分组需要列表');
  }
  final rawGroups = data['groups'] is List ? data['groups'] as List : const [];
  if (rawGroups.length > 256 ||
      strict && rawGroups.any((group) => group is! String)) {
    throw const FormatException('订阅分组无效或过多');
  }
  final groups = <String>[];
  for (final raw in rawGroups.whereType<String>()) {
    final group = raw.trim();
    if (group.isEmpty) continue;
    if (group.length > 128) throw const FormatException('订阅分组名称过长');
    if (!groups.contains(group)) groups.add(group);
  }
  final result = <String, dynamic>{
    'url': uri.toString(),
    'title': title,
    'groups': groups,
  };
  if (data.containsKey('at')) {
    result['at'] = stamp(data.requiredTime('at'));
  }
  return result;
}

Json? _bookmarkProjection(String id, Json data, bool strict) {
  if (strict) {
    _onlyKeys(data, {'space', 'card', 'at', 'gone', 'reason'}, '收藏');
  }
  final parts = _storyParts(id);
  if (data.flag('gone')) {
    if (strict && (data.containsKey('space') || data.containsKey('card'))) {
      throw const FormatException('撤稿占位不能携带正文或身份字段');
    }
    return {
      'gone': true,
      'reason': data.require('reason', limit: 512),
      if (data.containsKey('at')) 'at': stamp(data.requiredTime('at')),
    };
  }
  final space = data.require('space', limit: 128);
  final card = jsonObject(data['card'], '收藏元数据');
  final articleId = identifier(card.require('id', limit: 128));
  if (space != parts.$1 || articleId != parts.$2) {
    throw const FormatException('收藏标识与内容归属不匹配');
  }
  final result = <String, dynamic>{};
  if (_officialSpaces.contains(space)) {
    if (strict) _onlyKeys(card, {'id', 'revision'}, '官方内容引用');
    if (card.containsKey('revision')) card.positive('revision');
    result['space'] = space;
    result['card'] = {
      'id': articleId,
      if (card.containsKey('revision')) 'revision': card.integer('revision'),
    };
  } else {
    if (strict) {
      _onlyKeys(card, {
        'id',
        'kind',
        'title',
        'url',
        'published_at',
        'updated_at',
        'revision',
        'channel',
        'publisher',
        'byline',
        'author_id',
        'tags',
        'allow_offline',
        'ai_assisted',
      }, '收藏元数据');
    }
    final url = requireWeb(card.require('url', limit: 8192));
    if (hasPrivateParameters(url)) return null;
    final title = card.require('title', limit: 2048);
    final clean = <String, dynamic>{
      'id': articleId,
      'title': title,
      'url': url.toString(),
    };
    for (final field in [
      'kind',
      'channel',
      'publisher',
      'byline',
      'author_id',
    ]) {
      if (!card.containsKey(field)) continue;
      final value = card[field];
      if (field == 'byline' && value is String && value.trim().isEmpty) {
        continue;
      }
      clean[field] = card.require(field, limit: 512);
    }
    for (final field in ['published_at', 'updated_at']) {
      if (card.containsKey(field)) {
        clean[field] = stamp(card.requiredTime(field));
      }
    }
    if (card.containsKey('revision')) {
      clean['revision'] = card.positive('revision');
    }
    if (card.containsKey('tags')) {
      if (strict && card['tags'] is! List) {
        throw const FormatException('文章标签需要列表');
      }
      final tags = card.strings('tags');
      if (tags.length > 64 || tags.any((tag) => tag.length > 128)) {
        throw const FormatException('文章标签无效或过多');
      }
      clean['tags'] = tags;
    }
    for (final field in ['allow_offline', 'ai_assisted']) {
      if (card.containsKey(field)) {
        if (card[field] is! bool) throw FormatException('$field 需要布尔值');
        clean[field] = card[field];
      }
    }
    result['space'] = space;
    result['card'] = clean;
  }
  if (data.containsKey('at')) result['at'] = stamp(data.requiredTime('at'));
  return result;
}

Json? _readerPreference(Object? input, {bool strict = false}) {
  if (input == null) return null;
  try {
    final data = jsonObject(input, '阅读偏好');
    if (strict) _onlyKeys(data, _readerFields, '阅读偏好');
    final result = <String, dynamic>{};
    for (final field in ['theme', 'style']) {
      if (data.containsKey(field)) {
        final value = data.str(field);
        if (!_readerThemes.contains(value)) {
          throw const FormatException('备份只支持内置阅读主题');
        }
        result[field] = value;
      }
    }
    for (final field in ['mode', 'brightness']) {
      if (data.containsKey(field)) {
        final value = data.str(field);
        if (!{'system', 'light', 'dark'}.contains(value)) {
          throw const FormatException('阅读明暗偏好无效');
        }
        result[field] = value;
      }
    }
    if (data.containsKey('compact')) {
      if (data['compact'] is! bool) {
        throw const FormatException('紧凑布局偏好无效');
      }
      result['compact'] = data['compact'];
    }
    return result;
  } on FormatException {
    if (strict) rethrow;
    return null;
  }
}

(String, String) _storyParts(String id) {
  final separator = id.indexOf(':');
  if (separator <= 0 || separator != id.lastIndexOf(':')) {
    throw const FormatException('收藏标识无效');
  }
  final space = identifier(id.substring(0, separator));
  final article = identifier(id.substring(separator + 1));
  return (space, article);
}

void _validateItemId(String bucket, String id) {
  if (bucket == 'saved' || bucket == 'later') {
    _storyParts(id);
  } else if (!RegExp(r'^feed-[a-f0-9]{64}$').hasMatch(id)) {
    throw const FormatException('订阅标识无效');
  }
}

(String, String)? _goneKey(String id, Json value) {
  if (value.flag('gone')) return null;
  final parts = _storyParts(id);
  if (parts.$1 != value.str('space')) return null;
  return ('gone/${parts.$1}', parts.$2);
}

String _title(String bucket, String id, Json? value) {
  if (value == null) return '已删除';
  if (bucket == 'feeds') return value.str('title', '未命名订阅');
  if (value.flag('gone')) return '已撤回内容';
  final card = value.record('card');
  return card.str('title', card.str('id', id));
}
