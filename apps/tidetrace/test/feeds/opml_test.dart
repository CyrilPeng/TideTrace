import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/feeds/feeds.dart';

String opml(String body) => '<opml version="2.0"><body>$body</body></opml>';

void main() {
  group('S01 规范地址', () {
    test('只移除跟踪项、片段和默认端口，保留有语义的参数和路径', () {
      const input =
          ' HTTPS://NEWS.Example:443/a/../Feed/?a=1&utm_source=abc&b&a=2&fbclid=3&empty=&q=A+B%2FC#top ';
      final value = normalizeFeedUri(input);
      expect(
        value.toString(),
        'https://news.example/Feed/?a=1&b&a=2&empty=&q=A+B%2FC',
      );
      expect(normalizeFeedUri(value.toString()), value);
      expect(
        normalizeFeedUri('http://news.example:80?UTM_campaign=1').toString(),
        'http://news.example/',
      );
      expect(normalizeFeedUri('https://[::1]:8443/路径').port, 8443);
      expect(
        normalizeFeedUri('https://news.example/rss?token=sample&lang=zh').query,
        'token=sample&lang=zh',
      );
    });

    test('非法地址抛出不带私密输入的中文提示', () {
      for (final bad in [
        '',
        'news.example/feed',
        '/relative',
        '//example.org/test',
        'javascript:alert(1)',
        'file:///local',
        'data:text/html,abc',
        'https:///empty-host',
        'https://@news.example/',
        'https://reader:sample@news.example/',
        'https://news.example:0/',
        'https://news.example:65536/',
        'https://news.example:/',
        'https://news.example/%zz',
        'https://news.example/a\nb',
        'https://news.example/ab%0d%0a',
        'https://news.example/\\bad',
        'http://%2fexample.org',
        'https://news.example/?%ff=x',
        'https://news.example/${'a' * 8200}',
      ]) {
        expect(
          () => normalizeFeedUri(bad),
          throwsA(
            isA<FormatException>()
                .having((error) => error.source, '原文', isNull)
                .having((error) => error.message, '提示', contains('地址')),
          ),
          reason: bad.substring(0, bad.length.clamp(0, 48)),
        );
      }
    });
  });

  group('S01 OPML 预览与导出', () {
    test('同址合并分组，已有地址预归一，错误独立定位，取消无副作用', () {
      final existing = {'HTTPS://NEWS.example:443/old#home', '旧格式'};
      final plan = parseOpml(
        opml('''
        <outline text="科技">
          <outline text="研究">
            <outline text="一号" xmlUrl="https://news.example/new?lang=zh&amp;utm_medium=reader"/>
          </outline>
          <outline text="坏地址" xmlUrl="javascript:sample"/>
          <outline title="旧版" xmlUrl="https://news.example/old"/>
        </outline>
        <outline text="专题">
          <outline title="重名" xmlURL="https://NEWS.example:443/new?lang=zh#again" category="科技, 速读,速读"/>
          <outline title="两号" xmlUrl="https://news.example/new?lang=en"/>
        </outline>
        <outline text="只有网页" htmlUrl="https://news.example/"/>
        <outline type="rss" xmlUrl=""/>
        <outline isComment="true" xmlUrl="https://news.example/comment"/>
      '''),
        existing: existing,
      );
      expect(plan.additions, hasLength(2));
      expect(plan.additions.first.title, '一号');
      expect(plan.additions.first.url, 'https://news.example/new?lang=zh');
      expect(plan.additions.first.groups, ['科技', '研究', '专题', '速读']);
      expect(plan.additions.last.groups, ['专题']);
      expect(plan.duplicates, hasLength(2));
      expect(plan.duplicates.first, contains('第 5 个'));
      expect(plan.errors, hasLength(3));
      expect(plan.errors.first, contains('第 4 个'));
      expect(plan.errors.join(), isNot(contains('sample')));
      expect(existing, {'HTTPS://NEWS.example:443/old#home', '旧格式'});
    });

    test('无标题来源使用主机，显式选择的 RSS 保持普通订阅身份', () {
      final result = parseOpml(
        '\ufeff${opml('<outline xmlUrl="https://tidetrace.example/rss.xml"/>')}',
      );
      expect(result.additions.single.title, 'tidetrace.example');
      expect(result.additions.single.groups, isEmpty);
      expect(parseOpml(exportOpml([])).additions, isEmpty);
      expect(exportOpml([]), isNot(contains('tidetrace')));
    });

    test('多组、重名、重复地址、特殊字符和多值查询可导出再导入', () {
      const name = '风 & 潮 <"访谈"> 🐳';
      const group = 'A & B / <视角> 🪸';
      const url = 'https://news.example/feed?lang=zh&tag=1&tag=2';
      final text = exportOpml(const [
        FeedTarget(title: name, url: url, groups: [group, group, ' 新闻 ']),
        FeedTarget(title: '另一个标题', url: '$url#more', groups: ['新闻', '国际']),
        FeedTarget(title: '', url: 'http://example.org', groups: []),
      ]);
      expect(text, contains('version="2.0"'));
      expect(text, contains('&amp;tag=1&amp;tag=2'));
      expect(text, contains('&lt;'));
      final plan = parseOpml(text);
      expect(plan.errors, isEmpty);
      expect(plan.additions, hasLength(2));
      expect(plan.additions.first.groups, [group, '新闻', '国际']);
      expect(plan.additions.first.title, name);
      expect(plan.additions.first.url, url);
      expect(plan.additions.last.url, 'http://example.org/');
      expect(plan.additions.last.groups, isEmpty);
      expect(exportOpml(plan.additions), text);
      expect(
        parseOpml(text, existing: {url, 'http://example.org/'}).additions,
        isEmpty,
      );
    });

    test('跳过敏感地址，错误和重复提示都不包含凭据、标题、查询或路径', () {
      final urls = [
        'https://user:sample@news.example/private',
        for (final key in [
          'access_token',
          'Token',
          '%61pi_key',
          '%2561pi_key',
          'api-key',
          'auth_key',
          'key',
          'auth',
          'session_id',
          'passkey',
          'X-Amz-Signature',
          'password',
          'view=1;%ff',
        ])
          'https://news.example/private?$key=sample',
      ];
      final xml = opml(
        urls.map((url) => '<outline text="sample" xmlUrl="$url"/>').join(),
      );
      final plan = parseOpml(xml);
      expect(plan.additions, isEmpty);
      expect(plan.errors, hasLength(urls.length));
      expect(plan.errors.join(), isNot(contains('sample')));
      expect(plan.errors.join(), isNot(contains('private')));
      final export = exportOpml([
        for (final url in urls)
          FeedTarget(title: 'sample', url: url, groups: ['sample']),
        const FeedTarget(
          title: '公开',
          url: 'https://news.example/ok?q=1',
          groups: [],
        ),
      ]);
      expect(export, isNot(contains('sample')));
      expect(parseOpml(export).additions.single.title, '公开');
    });

    test('拒绝根节点错误、外部实体、重复属性和畸形 XML，错误中不带原文', () {
      for (final raw in [
        '',
        '<body/>',
        '<opml/>',
        '<opml><body/><body/></opml>',
        '<opml><body><outline xmlUrl="sample"></body></opml>',
        '<!DOCTYPE opml SYSTEM "https://news.example/sample">${opml('')}',
        '<!DOCTYPE opml [<!ENTITY ext SYSTEM "file:///sample">]>${opml('&ext;')}',
        opml('<outline text="sample" text="重复"/>'),
        opml('<outline text="&sample;"/>'),
        opml('<outline text="&#0;"/>'),
        opml('<outline text="\u0000"/>'),
      ]) {
        expect(
          () => parseOpml(raw),
          throwsA(
            isA<FormatException>()
                .having((error) => error.source, '原文', isNull)
                .having(
                  (error) => error.toString(),
                  '诊断',
                  isNot(contains('sample')),
                ),
          ),
        );
      }
    });

    test('限制深度、项目数量、输入和输出大小', () {
      expect(
        () => parseOpml(opml('${'<outline>' * 70}${'</outline>' * 70}')),
        throwsFormatException,
      );
      expect(
        () => parseOpml(opml('<outline/>' * 10001)),
        throwsFormatException,
      );
      expect(
        () => parseOpml(' ' * (4 * 1024 * 1024 + 1)),
        throwsFormatException,
      );
      expect(
        () => exportOpml([
          FeedTarget(
            title: 'a\u0001b',
            url: 'https://news.example/',
            groups: const [],
          ),
        ]),
        throwsFormatException,
      );
      expect(
        () => exportOpml([
          FeedTarget(
            title: 'a' * 30000,
            url: 'https://news.example/',
            groups: List.generate(150, (index) => '$index'),
          ),
        ]),
        throwsFormatException,
      );
    });
  });
}
