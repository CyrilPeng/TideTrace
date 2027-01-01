import 'package:xml/xml.dart';

import 'feed_uri.dart';
import 'input.dart';

class FeedTarget {
  const FeedTarget({
    required this.title,
    required this.url,
    required this.groups,
  });

  final String title;
  final String url;
  final List<String> groups;
}

class ImportPlan {
  const ImportPlan({
    required this.additions,
    required this.duplicates,
    required this.errors,
  });

  final List<FeedTarget> additions;
  final List<String> duplicates;
  final List<String> errors;
}

class _Source {
  _Source(this.uri);

  final Uri uri;
  String title = '';
  final groups = <String>{};

  void merge(String name, Iterable<String> labels) {
    if (title.isEmpty) title = name.trim();
    for (final label in labels) {
      final group = label.trim();
      if (group.isNotEmpty) groups.add(group);
    }
    if (groups.length > 256) throw tooComplex;
  }

  FeedTarget get target => FeedTarget(
    title: title.isEmpty ? uri.host : title,
    url: uri.toString(),
    groups: List.unmodifiable(groups),
  );
}

ImportPlan parseOpml(String raw, {Set<String> existing = const {}}) {
  final root = readXml(checkedInput(raw));
  final bodies = root.childElements.where(
    (node) => node.name.local.toLowerCase() == 'body',
  );
  if (root.name.local.toLowerCase() != 'opml' || bodies.length != 1) {
    throw const FormatException('请选择包含正文的 OPML 订阅文件');
  }
  final known = <String>{};
  for (final value in existing) {
    final address = resolveWeb(value);
    if (address != null) known.add(address.removeFragment().toString());
  }
  final sources = <String, _Source>{};
  final duplicates = <String>[];
  final errors = <String>[];
  var position = 0;

  void visit(XmlElement parent, List<String> groups) {
    for (final node in parent.childElements) {
      if (node.name.local.toLowerCase() != 'outline') continue;
      if (++position > maxRecords) throw tooComplex;
      final fields = {
        for (final attr in node.attributes)
          attr.name.qualified.toLowerCase(): attr.value.trim(),
      };
      if (fields['iscomment']?.toLowerCase() == 'true') continue;
      final title = fields['title'] ?? '';
      final name = title.isEmpty ? fields['text'] ?? '' : title;
      final address = fields['xmlurl'];
      final label = '第 $position 个大纲项';
      if (address == null) {
        final folder = node.childElements.any(
          (child) => child.name.local.toLowerCase() == 'outline',
        );
        if (folder) {
          visit(node, [...groups, if (name.isNotEmpty) name]);
        } else {
          errors.add('$label 缺少订阅地址');
        }
        continue;
      }
      final uri = resolveWeb(address)?.removeFragment();
      if (uri == null) {
        errors.add('$label 的订阅地址无效或含有账号密码');
      } else if (hasPrivateParameters(uri)) {
        errors.add('$label 含私密参数，请单独配置');
      } else {
        final key = uri.toString();
        if (known.contains(key)) {
          duplicates.add('$label 已在订阅中');
        } else {
          if (sources.containsKey(key)) {
            duplicates.add('$label 与文件中的来源重复，已合并分组');
          }
          final source = sources.putIfAbsent(key, () => _Source(uri));
          final categories = fields['category']?.split(',') ?? const <String>[];
          source.merge(name, [...groups, ...categories]);
        }
      }
      visit(node, groups);
    }
  }

  visit(bodies.single, const []);
  return ImportPlan(
    additions: List.unmodifiable(sources.values.map((source) => source.target)),
    duplicates: List.unmodifiable(duplicates),
    errors: List.unmodifiable(errors),
  );
}

String exportOpml(List<FeedTarget> sources) {
  if (sources.length > maxRecords) throw tooComplex;
  final unique = <String, _Source>{};
  var remaining = maxDocumentLength;
  for (final source in sources) {
    final uri = resolveWeb(source.url)?.removeFragment();
    if (uri == null || hasPrivateParameters(uri)) continue;
    if (source.groups.length > 256) throw tooComplex;
    remaining -= source.title.length + source.url.length;
    for (final group in source.groups) {
      remaining -= group.length;
    }
    if (remaining < 0) throw tooLarge;
    final target = unique.putIfAbsent(uri.toString(), () => _Source(uri));
    target.merge(source.title, source.groups);
  }

  final folders = <String, List<FeedTarget>>{};
  var outlines = 0;
  for (final source in unique.values) {
    final target = source.target;
    for (final group in target.groups.isEmpty ? const [''] : target.groups) {
      final members = folders.putIfAbsent(group, () => []);
      if (group.isNotEmpty && members.isEmpty) outlines++;
      if (++outlines > maxRecords) throw tooComplex;
      members.add(target);
    }
  }

  final output = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<opml version="2.0"><head><title>我的订阅</title></head><body>\n',
  );
  String attribute(String value) {
    if (invalidXmlText.hasMatch(value)) {
      throw const FormatException('订阅名或分组中包含无效字符');
    }
    return const XmlDefaultEntityMapping.xml().encodeAttributeValueWithQuotes(
      value,
      XmlAttributeType.DOUBLE_QUOTE,
    );
  }

  for (final folder in folders.entries) {
    if (folder.key.isNotEmpty) {
      output.writeln('<outline text=${attribute(folder.key)}>');
    }
    for (final target in folder.value) {
      output.writeln(
        '<outline type="rss" text=${attribute(target.title)} xmlUrl=${attribute(target.url)}/>',
      );
      if (output.length > maxDocumentLength) throw tooLarge;
    }
    if (folder.key.isNotEmpty) output.writeln('</outline>');
  }
  output.write('</body></opml>');
  if (output.length > maxDocumentLength) throw tooLarge;
  return output.toString();
}
