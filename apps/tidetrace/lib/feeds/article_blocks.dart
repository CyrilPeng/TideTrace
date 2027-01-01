import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

import '../core/values.dart' show Json;
import 'feed_uri.dart';
import 'input.dart';

const _ignored = {
  'head',
  'script',
  'style',
  'noscript',
  'template',
  'iframe',
  'object',
  'embed',
  'canvas',
  'svg',
  'math',
  'form',
  'input',
  'button',
  'select',
  'textarea',
  'audio',
  'video',
  'base',
  'link',
  'meta',
  'dialog',
  'nav',
};
const _sections = {
  'address',
  'article',
  'aside',
  'div',
  'dl',
  'dt',
  'dd',
  'figure',
  'figcaption',
  'footer',
  'header',
  'main',
  'p',
  'section',
  'summary',
  'table',
  'tr',
  'hr',
};
const _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
final _spaces = RegExp(r'\s+');
final _hidden = RegExp(
  r'(?:^|;)(?:display:none|visibility:hidden|opacity:0(?:\.0+)?(?:;|!|$))',
);
final _noise = RegExp(
  r'(?:^|[\s_-])(?:ads?|sidebar|menu|breadcrumb|share|social|comments?|related|recommendations?|newsletter|cookie|promo|advertisement|navigation)(?:[\s_-]|$)',
);
final _articleClass = RegExp(
  r'(?:^|\s)(?:(?:entry|post|story|article)[-_]?(?:body|content|text)|content-main|article)(?:\s|$)',
);
final _restrictedClass = RegExp(
  r'(?:pay[-_]?wall|login[-_]?(?:wall|required)|members?[-_]only|premium[-_]only|subscriber[-_]only|subscription[-_]required|metered[-_]wall)',
);
final _restrictedText = RegExp(
  r'(?:登录|登陆|注册|订阅|开通会员|付费购买|付费)(?:后|才|以|即可|可|继续|才能|方可|并|解锁|\s){0,8}(?:阅读|查看|浏览|访问|解锁|全文|完整内容)|仅限(?:会员|付费用户|订阅用户)|会员专享|剩余内容需|(?:sign in|log ?in|subscribe|register|purchase) (?:now )?to (?:continue|read|view|access|unlock)|(?:subscribers?|members?) only|subscription required',
  caseSensitive: false,
);
final _lockedMetadata = RegExp(
  r'"isAccessibleForFree"\s*:\s*"?false',
  caseSensitive: false,
);
final _pixel = RegExp(r'^(?:0|1)(?:px)?$');

String compactText(String value) => value.replaceAll(_spaces, ' ').trim();

String _readableText(Node root) {
  final text = StringBuffer();
  void append(Node node) {
    if (node is Text) {
      text.write(node.data);
    } else if (node is Element) {
      final tag = node.localName;
      final separate =
          _sections.contains(tag) ||
          _headings.contains(tag) ||
          tag == 'li' ||
          tag == 'br';
      if (separate) text.write(' ');
      node.nodes.forEach(append);
      if (separate) text.write(' ');
    }
  }

  append(root);
  return compactText(text.toString());
}

List<Json> plainBlocks(String value) {
  if (value.length > maxBodyLength) throw tooLarge;
  final blocks = <Json>[];
  for (final line in value.split(RegExp(r'\r?\n(?:[ \t]*\r?\n)+'))) {
    final text = line.trim();
    if (text.isNotEmpty) blocks.add({'type': 'paragraph', 'text': text});
    if (blocks.length > 4096) throw tooComplex;
  }
  return blocks;
}

List<Json> articleBlocks(String html, Uri base, {bool extract = false}) {
  if (html.length > maxBodyLength) throw tooLarge;
  if (html.trim().isEmpty) return [];
  final origin = normalizeFeedUri(base.toString());
  if ('<'.allMatches(html).take(16001).length > 16000) throw tooComplex;
  final Document document;
  try {
    document = html_parser.parse(html);
  } catch (_) {
    throw const FormatException('网页结构异常，无法解析正文');
  }
  final page = _Page(extract);
  page.inspect(document, 0);
  final body = document.body;
  if (page.restricted || body == null) return [];
  final root = extract ? page.article ?? page.main ?? body : body;
  if (extract && _restrictedText.hasMatch(_readableText(body))) return [];
  final writer = _Blocks(origin);
  writer.visit(root);
  writer.flush();
  final result = writer.blocks;
  if (extract) {
    final readable = result.where(
      (block) =>
          const {'paragraph', 'quote', 'list', 'code'}.contains(block['type']),
    );
    if (readable.isEmpty) return [];
    if (root == body &&
        readable.fold<int>(
              0,
              (length, block) => length + (block['text'] as String).length,
            ) <
            80) {
      return [];
    }
  }
  return result;
}

List<Json> xhtmlBlocks(XmlElement content, Uri base) {
  final body = Element.tag('body');
  var size = 0;
  void append(XmlNode node, Element parent, Uri origin) {
    if (node is XmlText || node is XmlCDATA) {
      final text = node.value ?? '';
      size += text.length;
      parent.nodes.add(Text(text));
    } else if (node is XmlElement) {
      final tag = node.name.local.toLowerCase();
      if (_ignored.contains(tag)) return;
      final element = Element.tag(tag);
      final current =
          resolveWeb(node.getAttribute('xml:base'), origin) ?? origin;
      for (final attr in node.attributes) {
        final key = attr.name.qualified.toLowerCase();
        if (key == 'src' || key == 'href' || key == 'data-src') {
          final url = resolveWeb(attr.value, current);
          if (url != null) element.attributes[key] = url.toString();
        } else {
          element.attributes[key] = attr.value;
        }
        size += (element.attributes[key] ?? '').length;
      }
      parent.nodes.add(element);
      for (final child in node.children) {
        append(child, element, current);
      }
    }
    if (size > maxBodyLength) throw tooLarge;
  }

  for (final child in content.children) {
    append(child, body, base);
  }
  _Page(false).inspect(body, 0);
  final writer = _Blocks(base);
  writer.visit(body);
  writer.flush();
  return writer.blocks;
}

class _Page {
  _Page(this.extract);

  final bool extract;
  bool restricted = false;
  int count = 0;
  Element? article;
  Element? main;
  int _articleLength = 0;

  int inspect(Node node, int depth, {bool excluded = false}) {
    if (depth > maxDepth || ++count > 32000) throw tooComplex;
    if (node is Text) return node.data.trim().length;
    if (node is! Element && node is! Document) return 0;
    final element = node is Element ? node : null;
    final name = element?.localName;
    final attrs = element?.attributes;
    final labels = '${attrs?['id'] ?? ''} ${attrs?['class'] ?? ''}'
        .toLowerCase();
    if (extract && element != null) {
      if (_restrictedClass.hasMatch(labels) ||
          attrs?['data-paywall'] == 'true' ||
          (name == 'input' && attrs?['type']?.toLowerCase() == 'password') ||
          (attrs?['itemprop'] == 'isAccessibleForFree' &&
              attrs?['content']?.toLowerCase() == 'false') ||
          (name == 'script' &&
              attrs?['type'] == 'application/ld+json' &&
              _lockedMetadata.hasMatch(element.text))) {
        restricted = true;
      }
    }
    final style = attrs?['style']?.toLowerCase().replaceAll(_spaces, '') ?? '';
    final skip =
        excluded ||
        _ignored.contains(name) ||
        element?.attributes.containsKey('hidden') == true ||
        attrs?['aria-hidden']?.toLowerCase() == 'true' ||
        _hidden.hasMatch(style) ||
        (extract &&
            (name == 'aside' ||
                _noise.hasMatch(labels) ||
                const {
                  'navigation',
                  'banner',
                  'complementary',
                  'contentinfo',
                }.contains(attrs?['role'])));
    var length = 0;
    final removed = <Node>{};
    for (final child in node.nodes) {
      final size = inspect(child, depth + 1, excluded: skip);
      if (size < 0) {
        removed.add(child);
      } else {
        length += size;
      }
    }
    if (skip) return -1;
    if (removed.isNotEmpty) node.nodes.removeWhere(removed.contains);
    if (extract && element != null) {
      if (name == 'main' || attrs?['role'] == 'main') main ??= element;
      if ((name == 'article' ||
              attrs?['role'] == 'article' ||
              _articleClass.hasMatch(labels)) &&
          length >= _articleLength &&
          length > 0) {
        article = element;
        _articleLength = length;
      }
    }
    return length;
  }
}

class _Blocks {
  _Blocks(this.base);

  final Uri base;
  final blocks = <Json>[];
  final _pending = StringBuffer();
  int _size = 0;

  void add(String type, String text, {Uri? url, Json? fields}) {
    if (text.isEmpty && url == null) return;
    if (blocks.length >= 4096) throw tooComplex;
    _size += text.length + (url?.toString().length ?? 0);
    if (_size > maxDocumentLength) throw tooLarge;
    blocks.add({
      'type': type,
      'text': text,
      if (url != null) 'url': url.toString(),
      ...?fields,
    });
  }

  void flush() {
    if (_pending.isEmpty) return;
    add('paragraph', compactText(_pending.toString()));
    _pending.clear();
  }

  void visit(Node node) {
    if (node is Text) {
      _pending.write(node.data);
      return;
    }
    if (node is! Element) return;
    final tag = node.localName;
    if (tag == 'br') {
      flush();
    } else if (tag == 'a') {
      final uri = resolveWeb(node.attributes['href'], base);
      if (uri == null) {
        node.nodes.forEach(visit);
        return;
      }
      flush();
      final text = compactText(node.text);
      add('link', text.isEmpty ? uri.host : text, url: uri);
      for (final image in node.querySelectorAll('img')) {
        visit(image);
      }
    } else if (tag == 'img') {
      final attrs = node.attributes;
      if (_pixel.hasMatch(attrs['width']?.trim() ?? '') ||
          _pixel.hasMatch(attrs['height']?.trim() ?? '')) {
        return;
      }
      final uri =
          resolveWeb(attrs['src'], base) ?? resolveWeb(attrs['data-src'], base);
      if (uri == null) return;
      flush();
      final alt = compactText(attrs['alt'] ?? attrs['title'] ?? '');
      add('image', alt, url: uri, fields: {'alt': alt});
    } else if (_headings.contains(tag) ||
        tag == 'blockquote' ||
        tag == 'pre' ||
        tag == 'code' ||
        tag == 'ol' ||
        tag == 'ul') {
      flush();
      if (_headings.contains(tag)) {
        add(
          'heading',
          _readableText(node),
          fields: {'level': int.parse(tag![1])},
        );
      } else if (tag == 'pre' || tag == 'code') {
        add('code', node.text.trimRight());
        return;
      } else if (tag == 'blockquote') {
        add('quote', _readableText(node));
      } else {
        final items = node.children
            .where((item) => item.localName == 'li')
            .map(_readableText)
            .where((text) => text.isNotEmpty)
            .toList();
        add(
          'list',
          items.join('\n'),
          fields: {'ordered': tag == 'ol', 'items': items},
        );
      }
      for (final embedded in node.querySelectorAll('a, img')) {
        if (embedded.localName == 'a') {
          final uri = resolveWeb(embedded.attributes['href'], base);
          if (uri != null) add('link', compactText(embedded.text), url: uri);
        } else {
          visit(embedded);
        }
      }
    } else {
      final section = _sections.contains(tag);
      if (section) flush();
      if (tag == 'td' || tag == 'th') _pending.write(' ');
      node.nodes.forEach(visit);
      if (section) flush();
    }
  }
}
