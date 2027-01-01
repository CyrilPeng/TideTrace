import 'dart:convert';

import 'package:xml/xml.dart';

import '../core/values.dart' show Fields, Json, stableId;
import 'article_blocks.dart';
import 'feed_date.dart';
import 'feed_uri.dart';
import 'input.dart';

class ParsedFeed {
  const ParsedFeed({required this.title, required this.entries});

  final String title;
  final List<FeedEntry> entries;
}

class FeedEntry {
  const FeedEntry({
    required this.id,
    required this.title,
    required this.summary,
    required this.author,
    required this.url,
    required this.publishedAt,
    required this.blocks,
  });

  final String id;
  final String title;
  final String summary;
  final String author;
  final String? url;
  final DateTime? publishedAt;
  final List<Json> blocks;
}

ParsedFeed parseFeed(String raw, Uri source) {
  final input = checkedInput(raw);
  final origin = normalizeFeedUri(source.toString());
  if (input.startsWith('{')) return _jsonFeed(readFeedJson(input), origin);
  if (input.startsWith('<')) {
    final root = readXml(input);
    if (root.name.local == 'rss') {
      final channel = root.child('channel');
      if (channel == null) throw const FormatException('RSS 缺少频道信息');
      return _rss(channel, origin, root.base(origin));
    }
    if (root.name.local == 'feed' &&
        (root.name.namespaceUri == null ||
            root.name.namespaceUri == 'http://www.w3.org/2005/Atom')) {
      return _atom(root, origin);
    }
  }
  throw const FormatException('无法识别订阅，请提供 RSS、Atom 或 JSON Feed');
}

class _Feed {
  _Feed(this.source);

  final Uri source;
  final _entries = <String, FeedEntry>{};
  int _count = 0;
  int _blockCount = 0;
  int _size = 0;

  void add({
    required String id,
    required String title,
    required String summary,
    required String author,
    required Uri? link,
    required String date,
    required List<Json> blocks,
  }) {
    if (++_count > maxRecords) throw tooComplex;
    if (title.isEmpty && summary.isEmpty && link == null && blocks.isEmpty) {
      return;
    }
    final text = title.isNotEmpty
        ? title
        : summary.isNotEmpty
        ? summary
        : _blockText(blocks);
    final headline = title.isNotEmpty
        ? title
        : text.isEmpty
        ? link?.host ?? source.host
        : String.fromCharCodes(text.runes.take(80));
    final key = id.isNotEmpty
        ? id
        : link?.removeFragment().toString() ??
              stableId(jsonEncode([source.toString(), headline, date]));
    if (_entries.containsKey(key)) return;
    _blockCount += blocks.length;
    if (_blockCount > 20000) throw tooComplex;
    _size +=
        key.length +
        headline.length +
        summary.length +
        author.length +
        (link?.toString().length ?? 0);
    for (final block in blocks) {
      _size += block.str('text').length + block.str('url').length;
    }
    if (_size > 3 * maxDocumentLength) throw tooLarge;
    _entries[key] = FeedEntry(
      id: key,
      title: headline,
      summary: summary,
      author: compactText(author),
      url: link?.toString(),
      publishedAt: feedDate(date),
      blocks: blocks,
    );
  }

  ParsedFeed finish(String title) {
    if (_count > 0 && _entries.isEmpty) {
      throw const FormatException('订阅中没有可读条目，请检查内容格式');
    }
    return ParsedFeed(
      title: title.isEmpty ? source.host : title,
      entries: List.unmodifiable(_entries.values),
    );
  }
}

String _blockText(List<Json> blocks) =>
    compactText(blocks.map((block) => block.str('text')).join(' '));

String _jsonAuthor(Json value) {
  final authors = value['authors'];
  if (authors is List) {
    final names = authors
        .whereType<Json>()
        .map((entry) => entry.str('name').trim())
        .where((name) => name.isNotEmpty)
        .toSet();
    if (names.isNotEmpty) return names.join('、');
  }
  return value.record('author').str('name').trim();
}

ParsedFeed _jsonFeed(Json data, Uri origin) {
  const versions = {
    'https://jsonfeed.org/version/1',
    'https://jsonfeed.org/version/1.1',
  };
  if (!versions.contains(data['version'])) {
    throw const FormatException('暂不支持此 JSON Feed 版本');
  }
  final items = data['items'];
  if (items is! List) throw const FormatException('JSON Feed 缺少条目列表');
  if (items.length > maxRecords) throw tooComplex;
  final feed = _Feed(origin);
  final byline = _jsonAuthor(data);
  for (final item in items.whereType<Json>()) {
    final url =
        resolveWeb(item.str('url'), origin) ??
        resolveWeb(item.str('external_url'), origin);
    final author = _jsonAuthor(item);
    final date = item.str('date_published').trim();
    var blocks = articleBlocks(item.str('content_html'), url ?? origin);
    if (blocks.isEmpty) blocks = plainBlocks(item.str('content_text'));
    feed.add(
      id: item.str('id').trim(),
      title: compactText(item.str('title')),
      summary: compactText(item.str('summary')),
      author: author.isEmpty ? byline : author,
      link: url,
      date: date.isEmpty ? item.str('date_modified').trim() : date,
      blocks: blocks,
    );
  }
  if (items.isNotEmpty && feed._count == 0) {
    throw const FormatException('JSON Feed 的条目格式错误');
  }
  return feed.finish(compactText(data.str('title')));
}

extension on XmlElement {
  Iterable<XmlElement> elements(String local) => childElements.where(
    (child) =>
        child.name.local == local &&
        child.name.namespaceUri == name.namespaceUri,
  );

  XmlElement? child(String local) => elements(local).firstOrNull;

  String field(String local) => child(local)?.innerText.trim() ?? '';

  Uri base(Uri parent) =>
      resolveWeb(getAttribute('xml:base'), parent) ?? parent;

  XmlElement? extensionField(String prefix, String local, String namespace) =>
      childElements
          .where(
            (element) =>
                element.name.local == local &&
                (element.name.namespaceUri == namespace ||
                    (element.name.prefix == prefix &&
                        element.name.namespaceUri == null)),
          )
          .firstOrNull;
}

String _markup(XmlElement element) =>
    element.childElements.isEmpty ? element.innerText : element.innerXml;

String _rssText(String raw, Uri base) {
  if (!raw.contains('<') && !raw.contains('&')) return compactText(raw);
  return _blockText(articleBlocks(raw, base));
}

ParsedFeed _rss(XmlElement channel, Uri origin, Uri parentBase) {
  const dc = 'http://purl.org/dc/elements/1.1/';
  const content = 'http://purl.org/rss/1.0/modules/content/';
  final feed = _Feed(origin);
  final base = channel.base(parentBase);
  for (final item in channel.elements('item')) {
    final itemBase = item.base(base);
    final guid = item.child('guid');
    final id = guid?.innerText.trim() ?? '';
    final link = item.child('link');
    Uri? url = link == null
        ? null
        : resolveWeb(link.innerText, link.base(itemBase));
    if (url == null &&
        guid?.getAttribute('isPermaLink')?.toLowerCase() != 'false') {
      url = resolveWeb(id);
    }
    final description = item.child('description');
    final encoded = item.extensionField('content', 'encoded', content);
    final htmlBase = item.getAttribute('xml:base') == null
        ? url ?? itemBase
        : itemBase;
    List<Json> readBody(XmlElement? node) =>
        node == null ? [] : articleBlocks(_markup(node), node.base(htmlBase));
    final short = readBody(description);
    final full = readBody(encoded);
    final creator =
        item.extensionField('dc', 'creator', dc)?.innerText.trim() ?? '';
    final date = item.field('pubDate');
    feed.add(
      id: id,
      title: _rssText(item.field('title'), itemBase),
      summary: _blockText(short),
      author: creator.isEmpty ? item.field('author') : creator,
      link: url,
      date: date.isEmpty
          ? item.extensionField('dc', 'date', dc)?.innerText.trim() ?? ''
          : date,
      blocks: full.isEmpty ? short : full,
    );
  }
  return feed.finish(_rssText(channel.field('title'), base));
}

String _atomAuthors(XmlElement node) => node
    .elements('author')
    .map((author) => author.field('name'))
    .where((name) => name.isNotEmpty)
    .toSet()
    .join('、');

Uri? _alternate(XmlElement entry, Uri base) {
  Uri? fallback;
  for (final node in entry.elements('link')) {
    final rel = node.getAttribute('rel')?.toLowerCase() ?? 'alternate';
    if (rel != 'alternate' &&
        rel != 'http://www.iana.org/assignments/relation/alternate') {
      continue;
    }
    final url = resolveWeb(node.getAttribute('href'), node.base(base));
    if (url == null) continue;
    final type = node.getAttribute('type')?.split(';').first.toLowerCase();
    if (type == null ||
        type == 'text/html' ||
        type == 'application/xhtml+xml') {
      return url;
    }
    fallback ??= url;
  }
  return fallback;
}

List<Json> _atomBlocks(XmlElement? node, Uri parent) {
  if (node == null || node.getAttribute('src') != null) return [];
  final type =
      node.getAttribute('type')?.split(';').first.trim().toLowerCase() ??
      'text';
  final base = node.base(parent);
  switch (type) {
    case 'html':
    case 'text/html':
      return articleBlocks(_markup(node), base);
    case 'xhtml':
    case 'application/xhtml+xml':
      return xhtmlBlocks(node, base);
    case 'text':
    case 'text/plain':
      return plainBlocks(node.innerText);
    default:
      return [];
  }
}

ParsedFeed _atom(XmlElement root, Uri origin) {
  final feed = _Feed(origin);
  final base = root.base(origin);
  final byline = _atomAuthors(root);
  for (final entry in root.elements('entry')) {
    final entryBase = entry.base(base);
    final link = _alternate(entry, entryBase);
    final author = _atomAuthors(entry);
    final date = entry.field('published');
    final hasBase =
        entry.getAttribute('xml:base') != null ||
        root.getAttribute('xml:base') != null;
    feed.add(
      id: entry.field('id'),
      title: _blockText(_atomBlocks(entry.child('title'), entryBase)),
      summary: _blockText(_atomBlocks(entry.child('summary'), entryBase)),
      author: author.isEmpty ? byline : author,
      link: link,
      date: date.isEmpty ? entry.field('updated') : date,
      blocks: _atomBlocks(
        entry.child('content'),
        hasBase ? entryBase : link ?? entryBase,
      ),
    );
  }
  return feed.finish(_blockText(_atomBlocks(root.child('title'), base)));
}
