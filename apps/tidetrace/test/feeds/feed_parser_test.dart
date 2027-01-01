import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/feeds/feeds.dart';

final source = Uri.parse('https://news.example/feeds/today.xml');

String rss(String items) =>
    '''
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"
    xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:atom="http://www.w3.org/2005/Atom">
  <channel><title>海 &amp; 风</title>$items</channel>
</rss>''';

String jsonFeed(List<Object?> items, {String version = '1.1'}) => jsonEncode({
  'version': 'https://jsonfeed.org/version/$version',
  'title': 'JSON 日报',
  'authors': [
    {'name': '编辑部'},
  ],
  'items': items,
});

void main() {
  group('S01 RSS 2.0', () {
    test('支持 BOM、CDATA、命名空间、相对链接、时区和全文优先级', () {
      final raw = rss('''
        <item>
          <guid isPermaLink="false">issue-1</guid>
          <title><![CDATA[<b>问答</b> &amp; 观察]]></title>
          <atom:link href="/ignored" rel="self"/>
          <link>../posts/one?lang=zh&amp;utm_source=rss</link>
          <description><![CDATA[<p>简述 &amp; 引言</p>]]></description>
          <content:encoded><![CDATA[<h2>背景</h2><p>原文。</p><img src="photo.jpg" alt="日落">]]></content:encoded>
          <dc:creator>作者甲</dc:creator><author>editor@example.org</author>
          <pubDate>Thu, 18 Jan 2024 07:04:05 +0830</pubDate>
        </item>
        <item><guid>issue-1</guid><title>重复副本</title></item>
        <item>
          <guid>https://news.example/articles/2</guid>
          <description>&lt;p&gt;第二篇&lt;/p&gt;</description>
          <dc:date>2024-02-29T05:00:00-03:30</dc:date>
        </item>
      ''');
      final result = parseFeed('\ufeff<?xml version="1.0"?>$raw', source);
      expect(result.title, '海 & 风');
      expect(result.entries, hasLength(2));
      final first = result.entries.first;
      expect(first.id, 'issue-1');
      expect(first.title, '问答 & 观察');
      expect(first.author, '作者甲');
      expect(first.summary, '简述 & 引言');
      expect(first.url, 'https://news.example/posts/one?lang=zh');
      expect(first.publishedAt, DateTime.utc(2024, 1, 17, 22, 34, 5));
      expect(first.blocks.map((block) => block['type']), [
        'heading',
        'paragraph',
        'image',
      ]);
      expect(first.blocks.last['url'], 'https://news.example/posts/photo.jpg');
      final second = result.entries.last;
      expect(second.title, '第二篇');
      expect(second.url, 'https://news.example/articles/2');
      expect(second.blocks.single['text'], '第二篇');
      expect(second.publishedAt, DateTime.utc(2024, 2, 29, 8, 30));
    });

    test('永久链接与外部 ID 各自去重，链接相同而 GUID 不同的保留', () {
      final raw = rss('''
        <item><title>同一篇</title><link>https://News.example:443/a?utm_medium=feed#hash</link></item>
        <item><title>另一标题</title><link>https://news.example/a</link></item>
        <item><title>另一次报道</title><link>https://news.example/a?id=1</link></item>
        <item><guid>a</guid><title>简报一</title><link>https://news.example/a</link></item>
        <item><guid>b</guid><title>简报二</title><link>https://news.example/a</link></item>
      ''');
      final entries = parseFeed(raw, source).entries;
      expect(entries.map((entry) => entry.title), [
        '同一篇',
        '另一次报道',
        '简报一',
        '简报二',
      ]);
      expect(entries.first.summary, isEmpty);
      expect(entries.first.blocks, isEmpty);
      expect(entries.first.url, 'https://news.example/a#hash');
    });

    test('无 ID 与链接时按来源、标题及时间推导，修改正文或调整条目顺序仍可识别', () {
      final news = rss(
        '''<item><title>观察</title><pubDate>1 Feb 2024 08:00 GMT</pubDate><description>旧版</description></item>''',
      );
      final id = parseFeed(news, source).entries.single.id;
      expect(id, isNotEmpty);
      expect(
        parseFeed(news.replaceAll('旧版', '新版'), source).entries.single.id,
        id,
      );
      expect(
        parseFeed(news.replaceAll('08:00', '08:01'), source).entries.single.id,
        isNot(id),
      );
      expect(
        parseFeed(
          news,
          Uri.parse('https://other.example/feed'),
        ).entries.single.id,
        isNot(id),
      );
    });

    test('正确处理 RFC 822 两位年、时区缩写与带注释的偏移', () {
      final cases = {
        'Fri, 21 Nov 97 09:55:06 -0600 (CST)': DateTime.utc(
          1997,
          11,
          21,
          15,
          55,
          6,
        ),
        '1 Jul 24 23:59 PDT': DateTime.utc(2024, 7, 2, 6, 59),
        'Tue, 2 Jan 2024 1:02:03 +08:00': DateTime.utc(2024, 1, 1, 17, 2, 3),
        '2024-02-29T23:59:59.123Z': DateTime.utc(2024, 2, 29, 23, 59, 59, 123),
      };
      for (final pair in cases.entries) {
        final result = parseFeed(
          rss('<item><title>测试</title><pubDate>${pair.key}</pubDate></item>'),
          source,
        );
        expect(result.entries.single.publishedAt, pair.value, reason: pair.key);
      }
    });

    test('坏日期按未知处理，禁止日历溢出或本地时区猜测', () {
      final invalid = [
        '2023-02-29T00:00:00Z',
        '2026-04-31T01:00:00Z',
        '2026-04-01T01:00:00',
        '2026-04-01T25:00:00Z',
        '2026-04-01T01:00:00+99:00',
        '31 Apr 2024 12:20 GMT',
        '29 Feb 2023 00:00:00 +0800',
        '1 May 2024 00:00:00 +1260',
        '2 Mar 2024 23:11:60 GMT',
        '32 Mar 2024 13:00:00',
        '1 Jun 2024 12:00 XYZ',
        '明天',
      ];
      final items = invalid
          .map(
            (date) => '<item><title>日报</title><pubDate>$date</pubDate></item>',
          )
          .join();
      final entries = parseFeed(rss(items), source).entries;
      expect(entries.length, invalid.length);
      expect(entries.map((entry) => entry.publishedAt), everyElement(isNull));
    });

    test('空条目可跳过，禁用永久链接的 GUID 和非法链接不成为原站入口', () {
      final raw = rss('''
        <item/><item><guid isPermaLink="false">https://news.example/id</guid>
        <link>javascript:sample</link><author>甲</author><title>只有标题</title></item>
      ''');
      final item = parseFeed(raw, source).entries.single;
      expect(item.author, '甲');
      expect(item.url, isNull);
      expect(item.blocks, isEmpty);
      expect(parseFeed(rss(''), source).entries, isEmpty);
    });
  });

  group('S01 Atom', () {
    test('支持前缀和 xml:base，挑选网页链接、内联 XHTML 与条目作者', () {
      const raw = '''
        <a:feed xmlns:a="http://www.w3.org/2005/Atom" xml:base="https://articles.example/archive/">
          <a:title type="html">&lt;b&gt;专栏&lt;/b&gt;</a:title>
          <a:author><a:name>作者甲</a:name></a:author>
          <a:entry xml:base="2026/">
            <a:id>urn:issue:1</a:id>
            <a:title>标题 &amp; 资料</a:title>
            <a:link rel="self" href="index.xml"/>
            <a:link rel="alternate" type="application/pdf" href="issue.pdf"/>
            <a:link rel="alternate" type="text/html" href="item"/>
            <a:published>2026-02-28T12:00:00+08:00</a:published>
            <a:updated>2026-03-01T10:00:00Z</a:updated>
            <a:author><a:name>作者乙</a:name><a:email>hidden@example.org</a:email></a:author>
            <a:summary type="html">&lt;p&gt;第一篇&lt;/p&gt;</a:summary>
            <a:content type="xhtml" xml:base="media/">
              <div xmlns="http://www.w3.org/1999/xhtml"><p>正文 &amp; 注释</p><img src="a.png" alt="插图"/></div>
            </a:content>
          </a:entry>
          <a:entry><a:id>urn:issue:1</a:id><a:title>重复</a:title></a:entry>
          <a:entry><a:id>second</a:id><a:title>第二篇</a:title><a:updated>2026-01-01T00:00:00Z</a:updated>
            <a:content type="text">&lt;b&gt;文字&lt;/b&gt; &amp; 2 &lt; 3</a:content>
          </a:entry>
        </a:feed>''';
      final result = parseFeed(raw, source);
      expect(result.title, '专栏');
      expect(result.entries, hasLength(2));
      final item = result.entries.first;
      expect(item.id, 'urn:issue:1');
      expect(item.author, '作者乙');
      expect(item.title, '标题 & 资料');
      expect(item.summary, '第一篇');
      expect(item.publishedAt, DateTime.utc(2026, 2, 28, 4));
      expect(item.url, 'https://articles.example/archive/2026/item');
      expect(item.blocks.first['text'], '正文 & 注释');
      expect(
        item.blocks.last['url'],
        'https://articles.example/archive/2026/media/a.png',
      );
      expect(result.entries.last.author, '作者甲');
      expect(result.entries.last.blocks.single['text'], '<b>文字</b> & 2 < 3');
      expect(result.entries.last.publishedAt, DateTime.utc(2026));
    });

    test('命名空间前缀的 XHTML 保留结构及各层基址，脚本不进入结果', () {
      const raw =
          '''<feed xmlns="http://www.w3.org/2005/Atom" xmlns:h="http://www.w3.org/1999/xhtml">
        <entry><title>标题</title><content type="xhtml"><h:div xml:base="/article/">
          <h:h3>背景</h:h3><h:script>bad()</h:script>
          <h:p>甲 &lt; 乙</h:p><h:div xml:base="images/"><h:img src="cover.png"/></h:div>
          <h:a href="ref">参考</h:a>
        </h:div></content></entry></feed>''';
      final blocks = parseFeed(raw, source).entries.single.blocks;
      expect(blocks.map((block) => block['type']), [
        'heading',
        'paragraph',
        'image',
        'link',
      ]);
      expect(blocks[1]['text'], '甲 < 乙');
      expect(blocks[2]['url'], 'https://news.example/article/images/cover.png');
      expect(blocks.last['url'], 'https://news.example/article/ref');
      expect(jsonEncode(blocks), isNot(contains('bad()')));
    });

    test('摘要、附件和外置正文都保留原网页入口，不取远程内容', () {
      const raw = '''<feed xmlns="http://www.w3.org/2005/Atom"><entry>
        <id>a</id><title>仅摘要</title><summary>摘要</summary>
        <link rel="enclosure" href="audio.mp3"/><link href="/page"/>
        <content type="html" src="https://other.example/full"/>
      </entry></feed>''';
      final item = parseFeed(raw, source).entries.single;
      expect(item.blocks, isEmpty);
      expect(item.url, 'https://news.example/page');
      expect(item.summary, '摘要');
    });
  });

  group('S01 JSON Feed', () {
    test('1.1 多作者和 HTML 优先，处理无效字段、重复项、纯文字和摘要', () {
      final raw = jsonFeed([
        null,
        7,
        {},
        {
          'id': 'a',
          'title': '标题',
          'url': '/news/one',
          'summary': '要点',
          'authors': [
            {'name': '甲'},
            {},
            {'name': '乙'},
            {'name': '甲'},
          ],
          'content_html': '<p>HTML</p><a href="related">来源</a>',
          'content_text': '备用',
          'date_published': '2026-01-01T07:05:00+08:00',
          'date_modified': '2026-03-01T01:00:00Z',
        },
        {'id': 'a', 'title': '重复'},
        {
          'id': 'b',
          'date_modified': '2026-03-01T01:00:00Z',
          'content_text': '纯文本 <b>标签</b> &amp;\n\n下一段',
        },
        {
          'id': 'c',
          'title': 5,
          'url': 'data:sample',
          'external_url': 'https://else.example/path',
          'summary': '摘要',
          'authors': false,
        },
      ]);
      final result = parseFeed(raw, source);
      expect(result.title, 'JSON 日报');
      expect(result.entries, hasLength(3));
      final item = result.entries.first;
      expect(item.id, 'a');
      expect(item.author, '甲、乙');
      expect(item.summary, '要点');
      expect(item.publishedAt, DateTime.utc(2025, 12, 31, 23, 5));
      expect(item.blocks.first['text'], 'HTML');
      expect(item.blocks.last['url'], 'https://news.example/news/related');
      final text = result.entries[1];
      expect(text.blocks.map((block) => block['text']), [
        '纯文本 <b>标签</b> &amp;',
        '下一段',
      ]);
      expect(text.author, '编辑部');
      expect(text.publishedAt, DateTime.utc(2026, 3, 1, 1));
      expect(result.entries.last.url, 'https://else.example/path');
      expect(result.entries.last.blocks, isEmpty);
    });

    test('1.0 author、转义引号和文本括号不会被误判为深层结构', () {
      final value = r'"[{' * 200;
      final item = parseFeed(
        jsonFeed([
          {
            'id': 'test',
            'author': {'name': '原作者'},
            'content_text': value,
          },
        ], version: '1'),
        source,
      ).entries.single;
      expect(item.author, '原作者');
      expect(item.blocks.single['text'], value);
      expect(parseFeed(jsonFeed([]), source).entries, isEmpty);
    });
  });

  test('损坏、超限、伪造和外部实体输入使用可展示中文错误', () {
    final invalid = [
      '',
      'sample',
      '<html><body>sample</body></html>',
      '<rss/>',
      '<feed xmlns="urn:sample"/>',
      '<rss><channel><item></channel></rss>',
      '<!DOCTYPE rss [<!ENTITY x SYSTEM "file:///sample">]>${rss('&x;')}',
      rss('<item/>'),
      rss('${'<div>' * 80}${'</div>' * 80}'),
      '{"items":[],"version":"sample"}',
      '{"sample":true}',
      '{"sample":',
      '{"version":"https://jsonfeed.org/version/1","items":{}}',
      jsonFeed([null, false]),
      jsonFeed([{}]),
      jsonFeed([], version: '2'),
      '{"items":${'[' * 80}${']' * 80}}',
      jsonFeed(List.filled(10001, {})),
      jsonFeed([
        {'content_text': 'x' * (1024 * 1024 + 1)},
      ]),
      'x' * (4 * 1024 * 1024 + 1),
    ];
    for (final raw in invalid) {
      expect(
        () => parseFeed(raw, source),
        throwsA(
          isA<FormatException>()
              .having((error) => error.source, '原文', isNull)
              .having(
                (error) => error.message,
                '中文提示',
                matches(RegExp('[一-龥]')),
              )
              .having(
                (error) => error.toString(),
                '敏感信息',
                isNot(contains('sample')),
              ),
        ),
      );
    }
    expect(
      () => parseFeed(rss(''), Uri.parse('file:///sample')),
      throwsFormatException,
    );
  });
}
