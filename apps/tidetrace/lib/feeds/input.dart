import 'dart:convert';

import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import '../core/values.dart' show Json;

const maxDocumentLength = 4 * 1024 * 1024;
const maxDepth = 64;
const maxRecords = 10000;
const maxBodyLength = 1024 * 1024;
const tooComplex = FormatException('内容层级过深或项目过多，请缩小范围后重试');
const tooLarge = FormatException('内容超出大小限制，请缩小范围后重试');

String checkedInput(String raw) {
  if (raw.length > maxDocumentLength) throw tooLarge;
  final input = raw.trim();
  if (input.isEmpty) throw const FormatException('内容为空，请检查输入');
  return input;
}

final invalidXmlText = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]',
  unicode: true,
);

class _Entities extends XmlDefaultEntityMapping {
  const _Entities() : super.xml();

  static final _reference = RegExp(
    r'&(?:#x[\da-fA-F]{1,8}|#\d{1,10}|\w{1,10});|&',
  );

  @override
  String decode(String input) {
    if (!input.contains('&')) return input;
    return input.replaceAllMapped(_reference, (match) {
      final reference = match[0]!;
      final value = reference.length > 1
          ? decodeEntity(reference.substring(1, reference.length - 1))
          : null;
      if (value == null || invalidXmlText.hasMatch(value)) {
        throw const FormatException('XML 中有无效的字符引用，请检查转义');
      }
      return value;
    });
  }
}

XmlElement readXml(String input) {
  if (invalidXmlText.hasMatch(input)) {
    throw const FormatException('XML 中包含无效字符');
  }
  try {
    final events = <XmlEvent>[];
    var depth = 0;
    var count = 0;
    for (final event in parseEvents(
      input,
      entityMapping: const _Entities(),
      validateDocument: true,
      validateNesting: true,
    )) {
      count++;
      if (event is XmlDoctypeEvent) {
        throw const FormatException('为了安全，请移除 XML 文档类型和外部实体声明');
      }
      if (event is XmlStartElementEvent) {
        count += event.attributes.length;
        if (depth >= maxDepth || event.attributes.length > 128) {
          throw tooComplex;
        }
        final names = <String>{};
        for (final attribute in event.attributes) {
          if (!names.add(attribute.name)) {
            throw const FormatException('XML 属性重复，请检查文件');
          }
        }
        if (!event.isSelfClosing) depth++;
      } else if (event is XmlEndElementEvent) {
        depth--;
      }
      if (count > 100000) throw tooComplex;
      events.add(event);
    }
    return XmlDocument(const XmlNodeDecoder().convert(events)).rootElement;
  } on XmlFormatException catch (error) {
    throw FormatException('XML 格式错误，请检查第 ${error.line} 行附近的标签');
  } on XmlException {
    throw const FormatException('XML 结构不完整，请检查文件');
  } on StateError {
    throw const FormatException('XML 缺少根元素');
  }
}

Json readFeedJson(String input) {
  var depth = 0;
  var count = 0;
  var inString = false;
  for (var index = 0; index < input.length; index++) {
    final code = input.codeUnitAt(index);
    if (inString) {
      if (code == 92) index++;
      if (code == 34) inString = false;
    } else if (code == 34) {
      inString = true;
    } else if (code == 123 || code == 91) {
      if (++depth > maxDepth) throw tooComplex;
    } else if (code == 125 || code == 93) {
      depth--;
    } else if (code == 44 && ++count > 100000) {
      throw tooComplex;
    }
  }
  try {
    final result = jsonDecode(input);
    if (result is Json) return result;
  } on FormatException {
    throw const FormatException('JSON Feed 格式错误，请检查文件');
  }
  throw const FormatException('JSON Feed 缺少订阅信息');
}
