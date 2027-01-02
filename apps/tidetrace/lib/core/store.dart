import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';

import 'edition.dart';
import 'values.dart';

class Mutation {
  const Mutation(this.bucket, this.id, this.value);
  const Mutation.remove(this.bucket, this.id) : value = null;
  final String bucket;
  final String id;
  final Json? value;
}

class LocalStore extends GeneratedDatabase {
  LocalStore(super.executor);
  factory LocalStore.memory() => LocalStore(NativeDatabase.memory());

  static Future<File> file() async {
    final folder = await getApplicationSupportDirectory();
    return File(paths.join(folder.path, 'tide-reader.sqlite'));
  }

  static Future<LocalStore> open() async {
    final database = LocalStore(
      NativeDatabase.createInBackground(await file()),
    );
    try {
      await database.ready();
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  @override
  int get schemaVersion => 2;

  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await customStatement(
        'CREATE TABLE records(bucket TEXT NOT NULL, id TEXT NOT NULL, body TEXT NOT NULL, PRIMARY KEY(bucket,id)) WITHOUT ROWID',
      );
      await _indexSchema();
    },
    onUpgrade: (migrator, from, to) async {
      if (from != 1 || to != 2) throw const UserProblem('本机资料版本需要兼容的阅读器');
      await transaction(() async {
        await _indexSchema();
        final rows = await customSelect(
          "SELECT id, body FROM records WHERE bucket IN ('articles','offline')",
        ).get();
        for (final row in rows) {
          final story = Story.restore(
            jsonObject(jsonDecode(row.read<String>('body'))),
          );
          await _index(story);
        }
      });
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys=ON');
      await customStatement('PRAGMA secure_delete=ON');
    },
  );

  Future<void> _indexSchema() => customStatement(
    'CREATE TABLE search_index(id TEXT PRIMARY KEY NOT NULL, space TEXT NOT NULL, terms TEXT NOT NULL, published TEXT NOT NULL) WITHOUT ROWID',
  );

  Future<void> ready() async {
    await customSelect('SELECT body FROM records LIMIT 1').get();
    await customSelect('SELECT terms FROM search_index LIMIT 1').get();
  }

  Future<Json?> get(String bucket, String id) async {
    final row = await customSelect(
      'SELECT body FROM records WHERE bucket=? AND id=?',
      variables: [Variable(bucket), Variable(id)],
    ).getSingleOrNull();
    return row == null
        ? null
        : jsonObject(jsonDecode(row.read<String>('body')));
  }

  Future<List<String>> ids(String bucket) async {
    final rows = await customSelect(
      'SELECT id FROM records WHERE bucket=? ORDER BY id',
      variables: [Variable(bucket)],
    ).get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  Future<Map<String, Json>> list(String bucket) async {
    final rows = await customSelect(
      'SELECT id,body FROM records WHERE bucket=? ORDER BY id',
      variables: [Variable(bucket)],
    ).get();
    return {
      for (final row in rows)
        row.read<String>('id'): jsonObject(
          jsonDecode(row.read<String>('body')),
        ),
    };
  }

  Future<void> _index(Story story) => customStatement(
    'INSERT OR REPLACE INTO search_index VALUES(?,?,?,?)',
    [story.key, story.space, story.searchable, story.card.str('published_at')],
  );

  Future<List<String>> find(
    String query, {
    String? space,
    int limit = 100,
  }) async {
    final terms = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .take(10)
        .toList();
    if (terms.isEmpty) return [];
    final filters = [
      if (space != null) 'space=?',
      for (final _ in terms) 'instr(terms,?)>0',
    ];
    final rows = await customSelect(
      "SELECT id FROM search_index WHERE ${filters.join(' AND ')} ORDER BY published DESC, id LIMIT ?",
      variables: [
        if (space != null) Variable(space),
        for (final term in terms) Variable(term),
        Variable(limit.clamp(1, 500)),
      ],
    ).get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  Future<void> apply(Iterable<Mutation> updates) => transaction(() async {
    for (final change in updates) {
      final body = change.value;
      if (body == null) {
        await customStatement('DELETE FROM records WHERE bucket=? AND id=?', [
          change.bucket,
          change.id,
        ]);
      } else {
        await customStatement('INSERT OR REPLACE INTO records VALUES(?,?,?)', [
          change.bucket,
          change.id,
          jsonEncode(body),
        ]);
      }
      if (change.bucket == 'articles' || change.bucket == 'offline') {
        final current =
            body ??
            await get(
              change.bucket == 'articles' ? 'offline' : 'articles',
              change.id,
            );
        if (current == null) {
          await customStatement('DELETE FROM search_index WHERE id=?', [
            change.id,
          ]);
        } else {
          final story = Story.restore(current);
          if (story.key != change.id) throw const FormatException('文章归属冲突');
          await _index(story);
        }
      }
    }
  });

  Future<void> put(String bucket, String id, Json? value) =>
      apply([Mutation(bucket, id, value)]);

  Future<bool> replaceReminder(String key, Json expected, Json next) async {
    final changed = await customUpdate(
      "UPDATE records SET body=? WHERE bucket='reminders' AND id=? AND body=?",
      variables: [
        Variable(jsonEncode(next)),
        Variable(key),
        Variable(jsonEncode(expected)),
      ],
    );
    return changed == 1;
  }

  Future<Set<String>> removals(String space) async =>
      (await list('gone/$space')).keys.toSet();

  Future<Set<String>> withdraw(String space, Iterable<Json> log) => transaction(
    () async {
      final known = await removals(space);
      final changes = <Mutation>[];
      final removed = <String>{};
      final removedReminders = <String>{};
      for (final row in log) {
        final id = identifier(row.require('id'));
        if (known.contains(id)) continue;
        removed.add(id);
        changes.add(
          Mutation('gone/$space', id, {
            'reason': row.str('reason'),
            'revision': row.integer('revision'),
          }),
        );
        final key = '$space:$id';
        if (await get('reminders', key) != null) removedReminders.add(key);
        if (await get('saved', key) != null) {
          changes.add(
            Mutation('saved', key, {'gone': true, 'reason': row.str('reason')}),
          );
        }
        for (final bucket in [
          'articles',
          'offline',
          'later',
          'history',
          'following',
          'seen',
          'claims',
          'reminders',
          'progress',
          'alert',
        ]) {
          changes.add(Mutation.remove(bucket, key));
        }
      }
      if (removed.isEmpty) return removedReminders;
      for (final bucket in ['editions', 'archive/$space']) {
        final issues = await list(bucket);
        for (final entry in issues.entries) {
          if (bucket == 'editions' && entry.key != space) continue;
          final data = entry.value;
          final home = data.record('home');
          home['items'] = home
              .objects('items')
              .where((item) => !removed.contains(item.str('id')))
              .toList();
          for (final name in ['placements', 'messages']) {
            home[name] = home
                .objects(name)
                .where((item) => !removed.contains(item.str('item_id')))
                .toList();
          }
          data.record('details').removeWhere((key, _) => removed.contains(key));
          changes.add(Mutation(bucket, entry.key, data));
        }
      }
      await apply(changes);
      return removedReminders;
    },
  );

  Future<void> commitEdition(
    Edition edition, {
    String? etag,
    DateTime? syncedAt,
  }) => transaction(() async {
    final space = edition.space;
    final old = await get('editions', space);
    final previous = old?.record('manifest').integer('sequence') ?? 0;
    if (previous > edition.sequence) throw const UserProblem('已有更新的内容，请重新刷新');
    final removed = await removals(space);
    if (edition.stories.any((story) => removed.contains(story.id))) {
      throw const UserProblem('撤回状态已变化，请刷新');
    }
    final updates = <Mutation>[];
    if (old != null && previous < edition.sequence) {
      final bucket = 'archive/$space';
      updates.add(Mutation(bucket, previous.toString(), old));
      final older = (await list(bucket)).keys.map(int.parse).toList()
        ..sort((left, right) => right.compareTo(left));
      for (final stale in older.skip(9)) {
        updates.add(Mutation.remove(bucket, stale.toString()));
      }
    }
    updates.add(Mutation('editions', space, edition.data));
    updates.add(
      Mutation('connections', space, {
        'sequence': edition.sequence,
        'etag': etag,
        'at': stamp(syncedAt ?? DateTime.now()),
      }),
    );
    for (final story in edition.stories) {
      final cached = await get('articles', story.key);
      if (cached != null) {
        final prior = Story.restore(cached);
        if (previous == edition.sequence && story.revision != prior.revision) {
          throw const FormatException('同一批次的条目修订不一致');
        }
        if (!story.hasDetail &&
            prior.hasDetail &&
            story.revision == prior.revision) {
          updates.add(
            Mutation(
              'articles',
              story.key,
              story.withDetail(prior.detail).toJson(),
            ),
          );
          continue;
        }
      }
      updates.add(Mutation('articles', story.key, story.toJson()));
    }
    await apply(updates);
  });

  Future<bool> cacheDetail(Story story) => transaction(() async {
    if (await get('gone/${story.space}', story.id) != null) return false;
    final current = await get('articles', story.key);
    if (current != null) {
      final card = Story.restore(current);
      if (card.revision != story.revision) return false;
      story = card.withDetail(story.detail);
    }
    await put('articles', story.key, story.toJson());
    return true;
  });
}
