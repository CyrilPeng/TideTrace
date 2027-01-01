import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/values.dart';

final origin = Uri.parse('https://api.tidetrace.example');
Json sample() =>
    readObject(File('assets/sample/edition.json').readAsStringSync());
Edition parseSample(Json data) => Edition.parse(
  data,
  space: sampleSpace,
  origin: origin,
  requireDetails: true,
);

void replaceField(Json root, String path, Object? value) {
  final keys = path.substring(1).split('/');
  dynamic current = root;
  for (final field in keys.take(keys.length - 1)) {
    current = current[current is List ? int.parse(field) : field];
  }
  current[current is List ? int.parse(keys.last) : keys.last] = value;
}

void main() {
  final suite = readObject(
    File('../../contracts/v1/fixtures/cases.json').readAsStringSync(),
  );
  final now = suite.requiredTime('at');
  test('the contract and sample stay byte-identical', () {
    expect(
      File('assets/sample/edition.json').readAsBytesSync(),
      File('../../contracts/v1/fixtures/edition.json').readAsBytesSync(),
    );
    final issue = parseSample(sample());
    expect(issue.stories.length, 14);
    expect(issue.lead(now, issue.stories)?.id, 'signal');
    expect(issue.stories.first.timeline.first.str('id'), 'step3');
    expect(
      issue.stories.where((story) => story.isDeal).first.deal.destination(now),
      isNotNull,
    );
    expect(parseSample(jsonObject(jsonDecode(issue.encode()))).sequence, 42);
  });
  for (final item in suite.objects('cases')) {
    test('v1: ${item.str('name')}', () {
      final input = sample();
      replaceField(input, item.str('path'), item['value']);
      switch (item.str('expect')) {
        case 'reject':
          expect(() => parseSample(input), throwsFormatException);
        case 'suppress':
          final result = parseSample(input);
          expect(result.stories.any((story) => story.id == 'letter'), isFalse);
          expect(result.data.record('details').containsKey('letter'), isFalse);
          expect(
            result.messages.any((row) => row.str('item_id') == 'letter'),
            isFalse,
          );
        case 'skip':
          expect(parseSample(input).skipped, 1);
        case 'disable':
          expect(parseSample(input).stories[8].deal.destination(now), isNull);
        default:
          fail('unknown vector');
      }
    });
  }
  test('unsafe or ambiguous presentation is not promoted', () {
    final input = sample();
    final placement = input.record('home').objects('placements').first;
    input.record('home')['placements'] = [placement, placement];
    final issue = parseSample(input);
    expect(issue.lead(now, issue.stories), isNull);
    expect(
      issue.lead(now.add(const Duration(days: 20)), issue.stories),
      isNull,
    );
    expect(issue.stories.first.id, 'signal');
  });
  test('origin, ids, timezone and type checks', () {
    expect(webUri('https://user:password@site.example'), isNull);
    expect(webUri('http://remote.example'), isNull);
    expect(webUri('http://127.0.0.1:8000', local: true), isNotNull);
    expect(() => identifier('../folder'), throwsFormatException);
    expect(parseTime('2027-02-30T10:35:00Z'), isNull);
    expect(parseTime('2027-01-01T10:35:00'), isNull);
    expect(parseTime('2027-01-01T20:00:00+08:00'), now);
    expect(
      () => IssueManifest.parse(
        origin,
        sample().record('manifest'),
        previous: 43,
      ),
      throwsFormatException,
    );
  });
}
