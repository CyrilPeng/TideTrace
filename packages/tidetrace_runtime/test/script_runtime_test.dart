import 'dart:convert';

import 'package:test/test.dart';
import 'package:tidetrace_runtime/tidetrace_runtime.dart';

const runtime = ScriptRuntime();

Matcher failsWith(String code) =>
    throwsA(isA<ScriptException>().having((error) => error.code, 'code', code));

void main() {
  test(
    'validates with the runtime parser without evaluating the script',
    () async {
      await runtime.startValidation('return input.response.items;').result;
      await expectLater(
        runtime.startValidation('return ;').result,
        failsWith('syntax'),
      );
      await expectLater(
        runtime.startValidation('return true ? input : globalThis;').result,
        failsWith('denied'),
      );
      const limited = ScriptRuntime(maxSteps: 1);
      await expectLater(
        limited.startValidation('return input;').result,
        failsWith('stepLimit'),
      );
      final pending = runtime.startValidation('return input;');
      final cancelled = expectLater(pending.result, failsWith('cancelled'));
      pending.cancel();
      await cancelled;
    },
  );

  test('normalizes a page and filters empty titles', () async {
    const script = '''
      return input.items.map(item => ({
        title: item.title.trim(),
        url: item.url.trim(),
        text: item.text.trim()
      })).filter(item => item.title.length > 0);
    ''';
    final result = await runtime.run(script, {
      'items': [
        {'title': ' 潮汐 ', 'url': ' https://example.org/a ', 'text': ' 摘要 '},
        {'title': '  ', 'url': '', 'text': ''},
      ],
    });
    expect(jsonDecode(jsonEncode(result)), [
      {'title': '潮汐', 'url': 'https://example.org/a', 'text': '摘要'},
    ]);
  });

  test('processes two pages, indices, arithmetic and detail lookup', () async {
    const script = '''
      const rows = input.items.filter(row => row.enabled && row.id !== null);
      return rows.map((row, index) => ({
        id: String(row.id),
        rank: input.offset + index + 1,
        points: Number(row.points) * 2 + 1,
        label: row.tags[0].toUpperCase() + ": " + row["title"].trim()
      }));
    ''';
    final pages = <Object?>[];
    for (final ids in [
      [50, 73],
      [91],
    ]) {
      final result = await runtime.run(script, {
        'offset': pages.length,
        'items': [
          {'enabled': false},
          for (final id in ids)
            {
              'id': id,
              'enabled': true,
              'title': ' 话题 ',
              'points': '2.5',
              'tags': ['top'],
            },
        ],
      });
      pages.addAll(result as List);
    }
    expect(pages, [
      for (final (index, id) in [50, 73, 91].indexed)
        {'id': '$id', 'rank': index + 1, 'points': 6, 'label': 'TOP: 话题'},
    ]);
    expect(await runtime.run('input[1].label.slice(-2)', pages), '话题');
  });

  test('formats an authorized share with or without attribution', () async {
    const script = r'''
      const author = (input.author ?? "").trim();
      return [input.title.trim(), author, input.url]
          .filter(line => line.length > 0).join("\n");
    ''';
    final article = {'title': ' 海风 ', 'url': 'https://example.org/b'};
    expect(await runtime.run(script, article), '海风\nhttps://example.org/b');
    article['author'] = ' 读者 ';
    expect(await runtime.run(script, article), '海风\n读者\nhttps://example.org/b');
  });

  test('keeps nested arrow bindings local, including shadowed names', () async {
    const script = '''
      return input.map((group, index) => ({
        names: group.map((name, index) => name.trim() + index),
        outer: index,
        ids: group.map(group => group.length)
      }));
    ''';
    expect(
      await runtime.run(script, [
        [' a ', 'b'],
        ['c'],
      ]),
      [
        {
          'names': ['a0', 'b1'],
          'outer': 0,
          'ids': [3, 1],
        },
        {
          'names': ['c0'],
          'outer': 1,
          'ids': [1],
        },
      ],
    );
  });

  test(
    'short circuits and applies precedence and UTF-16 string operations',
    () async {
      const script = r'''
      const title = input.title.toLowerCase();
      return {
        valid: title.startsWith('a') && title.endsWith('z') && title.includes('b'),
        excerpt: title.slice(1, 3),
        value: !input.hidden ? (2 + 3 * 4) / 2 : input.missing.foo,
        fallback: input.missing || 'ok',
        defined: false ?? true,
        escaped: '\u6f6e\t\'x\'',
        numbers: [-5 % 3, +"2", 2e2, Boolean(0), 2 < 3 === true],
        length: '🌊'.length
      };
    ''';
      expect(await runtime.run(script, {'title': 'ABCZ'}), {
        'valid': true,
        'excerpt': 'bc',
        'value': 7,
        'fallback': 'ok',
        'defined': false,
        'escaped': "潮\t'x'",
        'numbers': [-2, 2, 200, false, true],
        'length': 2,
      });
    },
  );

  test(
    'copies data before dispatch and accepts every JSON root type',
    () async {
      final input = <String, Object?>{
        'values': [true, 2.25, null, '文字'],
      };
      final result = runtime.run('input', input);
      input.clear();
      expect(await result, {
        'values': [true, 2.25, null, '文字'],
      });
      for (final value in [null, true, 1, 2.5, 'value', [], {}]) {
        expect(await runtime.run('return input;', value), value);
      }
    },
  );

  test(
    'rejects unsupported grammar and validates even unselected branches',
    () async {
      for (final source in [
        '',
        'while (true) {}',
        'input.x = 1',
        'input.items.map(row => {id: row.id})',
        'return 1; return 2;',
        'input.map(row => row + )',
        'input[0]++',
        'const id = 1; const id = 2; return id;',
        'return "unclosed',
        'false ? input.a = 3 : 1',
        'return 1 ?? 2 || 3',
        'return\ninput',
        'input.map((item, item) => item)',
        'input.map(item\n=> item)',
        'false && input.slice(1, 2, 3)',
        'true ? 1 : input.toUpperCase(1)',
      ]) {
        await expectLater(
          runtime.run(source, []),
          throwsA(isA<ScriptException>()),
          reason: source,
        );
      }
    },
  );

  test(
    'denies external capabilities, executable names and prototype access',
    () async {
      for (final script in [
        'fetch("https://example.org")',
        'false && eval("input")',
        'input.map(item => process.env)',
        'globalThis',
        'input.constructor',
        'input["__pro" + "to__"]',
        'input["prototype"]',
        'input.open()',
        'input.map(item => item).push(1)',
        'Function("return 1")()',
      ]) {
        await expectLater(
          runtime.run(script, []),
          failsWith('denied'),
          reason: script,
        );
      }
    },
  );

  test('isolates bindings and treats input text as inert data', () async {
    const content = 'return fetch("https://example.org");';
    expect(
      await runtime.run('const secret = input; return secret', content),
      content,
    );
    await expectLater(runtime.run('secret', null), failsWith('denied'));
    await expectLater(
      runtime.run('input.map(1)', []),
      throwsA(isA<ScriptException>()),
    );
    await expectLater(
      runtime.run('input.map(row => row)', {}),
      failsWith('type'),
    );
    await expectLater(runtime.run('input.title.trim()', {}), failsWith('type'));
  });

  test(
    'rejects non-JSON data, invalid numbers, cycles and missing results',
    () async {
      final cycle = <Object?>[];
      cycle.add(cycle);
      for (final value in [
        cycle,
        double.infinity,
        double.nan,
        {1: true},
        Object(),
        () {},
      ]) {
        await expectLater(
          runtime.run('input', value),
          failsWith('invalidInput'),
        );
      }
      await expectLater(
        runtime.run('input.absent', {}),
        failsWith('invalidOutput'),
      );
      await expectLater(runtime.run('1 / 0', null), failsWith('type'));
      await expectLater(runtime.run('Number("bad")', null), failsWith('type'));
    },
  );

  test(
    'reports a source location without echoing data or script text',
    () async {
      try {
        await runtime.run('return secretField;', 'sensitive data');
        fail('unexpected success');
      } on ScriptException catch (error) {
        expect(error.offset, 7);
        expect(error.toString(), isNot(contains('secretField')));
        expect(error.toString(), isNot(contains('sensitive data')));
      }
    },
  );

  test(
    'handles computed keys, nested callbacks, null and literal punctuation',
    () async {
      const script = '''
      const suffix = input['suffix'];
      return input.pages.map(page => page.map((row, index) => ({
        label: row[input.field] ?? suffix,
        missing: row.title === null,
        first: row.title && row.title[0],
        key: [index, '+', '?', 'return', ']', null].join('|')
      }))).slice(-1);
    ''';
      expect(
        await runtime.run(script, {
          'suffix': '无标题',
          'field': 'title',
          'pages': [
            [],
            [
              {'title': null},
              {'title': '潮迹'},
            ],
          ],
        }),
        [
          [
            {
              'label': '无标题',
              'missing': true,
              'first': null,
              'key': '0|+|?|return|]|',
            },
            {
              'label': '潮迹',
              'missing': false,
              'first': '潮',
              'key': '1|+|?|return|]|',
            },
          ],
        ],
      );
    },
  );

  test('rejects capabilities in dormant callbacks and dynamic keys', () async {
    await expectLater(
      runtime.run('input.filter(row => host.read(row))', []),
      failsWith('denied'),
    );
    await expectLater(
      runtime.run('input.item[input.key]', {'item': {}, 'key': 'constructor'}),
      failsWith('denied'),
    );
    await expectLater(
      runtime.run(r'input["\u005f_proto__"]', {}),
      failsWith('denied'),
    );
    await expectLater(
      runtime.run('({"__proto__": {}})', null),
      failsWith('denied'),
    );
  });
}
