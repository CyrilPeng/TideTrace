import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/feeds/feeds.dart';

final page = Uri.parse('https://news.example/posts/2026/story');

void main() {
  group('R03 正文块', () {
    test('保留段落、标题、链接、图注、列表、引用、代码和版权顺序', () {
      final blocks = articleBlocks('''
        <h2>事件 &amp; 日期</h2>
        <p>第一<strong>段</strong>。<br>换行。</p>
        <p>参见<a href="../ref?x=2&amp;y=3#note">原始说明</a>。</p>
        <figure><img alt="晚霞" src="./image.png" onload="bad()"><figcaption>图一，海边。</figcaption></figure>
        <ol><li>阶段一</li><li>阶段二</li></ol>
        <blockquote>引述内容</blockquote>
        <pre><code>  if (ready) {\n    run();\n  }</code></pre>
        <footer>© 来源</footer>
      ''', page);
      expect(blocks.map((block) => block['type']), [
        'heading',
        'paragraph',
        'paragraph',
        'paragraph',
        'link',
        'paragraph',
        'image',
        'paragraph',
        'list',
        'quote',
        'code',
        'paragraph',
      ]);
      expect(blocks.first, {'type': 'heading', 'text': '事件 & 日期', 'level': 2});
      expect(blocks[1]['text'], '第一段。');
      expect(blocks[4]['text'], '原始说明');
      expect(blocks[4]['url'], 'https://news.example/posts/ref?x=2&y=3#note');
      expect(blocks[6]['url'], 'https://news.example/posts/2026/image.png');
      expect(blocks[6]['text'], '晚霞');
      expect(blocks[7]['text'], '图一，海边。');
      expect(blocks[8]['items'], ['阶段一', '阶段二']);
      expect(blocks[8]['ordered'], isTrue);
      expect(blocks[8]['text'], '阶段一\n阶段二');
      expect(blocks[10]['text'], '  if (ready) {\n    run();\n  }');
      expect(blocks.last['text'], '© 来源');
      expect(jsonEncode(blocks), isNot(contains('onload')));
    });

    test('忽略脚本、隐藏节点、表单、嵌入对象、事件、基址劫持和追踪像素', () {
      final blocks = articleBlocks('''
        <html><head><base href="https://bad.example/"><title>隐藏标题</title></head><body>
        <script>sample()</script><style>sample</style><!-- sample -->
        <form><p>sample</p><input value="sample"></form><button>sample</button>
        <iframe src="https://bad.example/">sample</iframe><object>sample</object>
        <template>sample</template><svg><text>sample</text></svg><canvas>sample</canvas>
        <p hidden>sample</p><p aria-hidden="true">sample</p>
        <p style="color:red; display: none!important">sample</p>
        <div style="visibility: hidden"><p>sample</p></div>
        <ul><li>清单<script>sample()</script></li><li hidden>sample</li></ul>
        <img width="1" height="1" src="https://bad.example/sample">
        <img src="/real.png" alt="照片" onerror="sample()">
        <a href="ok" onclick="sample()">网页</a>
        </body></html>
      ''', page);
      expect(jsonEncode(blocks), isNot(contains('sample')));
      expect(jsonEncode(blocks), isNot(contains('bad.example')));
      expect(blocks.map((block) => block['type']), ['list', 'image', 'link']);
      expect(blocks[1]['url'], 'https://news.example/real.png');
      expect(blocks[2]['url'], 'https://news.example/posts/2026/ok');
    });

    test('危险链接只保留可见文字，危险图片丢弃，可解析协议相对地址', () {
      final blocks = articleBlocks('''
        <a href="jav&#x61;script:alert(1)">一个</a>
        <a href="java&#10;script:alert(1)">两个</a>
        <a href="https://user:sample@news.example/">三个</a>
        <a href="data:text/html,invalid">四个</a>
        <a href="file:///local">五个</a>
        <img src="data:image/png,invalid"><img src="javascript:alert(1)">
        <img src="//static.example/photo.jpg?utm_source=mail">
        <a href="#note">注释</a>
      ''', page);
      expect(blocks.first['text'], '一个 两个 三个 四个 五个');
      expect(
        blocks
            .where((block) => block['url'] != null)
            .map((block) => block['url']),
        [
          'https://static.example/photo.jpg',
          'https://news.example/posts/2026/story#note',
        ],
      );
      expect(jsonEncode(blocks), isNot(contains('sample')));
    });

    test('纯文字、实体、畸形片段和空白得到可序列化结果', () {
      expect(articleBlocks('   ', page), isEmpty);
      expect(articleBlocks('<script>alert(1)</script>', page), isEmpty);
      expect(
        articleBlocks('甲 &lt; 乙 &amp; 丙', page).single['text'],
        '甲 < 乙 & 丙',
      );
      final blocks = articleBlocks('<p>第一段<p>第二段<em>补充', page);
      expect(blocks.map((block) => block['text']), ['第一段', '第二段补充']);
      expect(jsonDecode(jsonEncode(blocks)), blocks);
    });

    test('嵌套列表、引用和独立代码保留文本边界', () {
      final blocks = articleBlocks('''
        <ol><li>第一项<ul><li>子项甲</li><li>子项乙</li></ul></li><li>第二项</li></ol>
        <blockquote><p>第一句</p><p>第二句</p></blockquote>
        <code>if (a &lt; b) print(a);</code>
      ''', page);
      expect(blocks.first['items'], ['第一项 子项甲 子项乙', '第二项']);
      expect(blocks[1]['text'], '第一句 第二句');
      expect(blocks.last['type'], 'code');
      expect(blocks.last['text'], 'if (a < b) print(a);');
    });

    test('列表和引用中的链接、图片可单独打开', () {
      final blocks = articleBlocks('''
        <blockquote>引文<a href="/cite">出处</a></blockquote>
        <ul><li>图片<a href="/gallery"><span><img src="/a.jpg"></span></a></li></ul>
      ''', page);
      expect(blocks.map((block) => block['type']), [
        'quote',
        'link',
        'list',
        'link',
        'image',
      ]);
      expect(blocks[1]['url'], 'https://news.example/cite');
      expect(blocks.last['url'], 'https://news.example/a.jpg');
    });
  });

  group('R03 本地正文识别', () {
    test('优先选择可见文章，保留作者和权利说明，排除侧栏、评论及推荐', () {
      final blocks = articleBlocks(
        '''
        <nav>导航</nav><p>列表页</p><article>短文</article>
        <aside><article>${'广告' * 120}</article></aside>
        <div hidden><article>${'隐藏' * 200}</article></div>
        <main><article>
          <header><h1>潮汐观察</h1><p class="byline">作者甲</p></header>
          <p>航道变化来自新的测量结果。</p>
          <p class="post-share">转发</p><div id="comments">评论</div><div class="related">其他文章</div>
          <footer>© 原站</footer>
        </article></main><footer>全站导航</footer>
      ''',
        page,
        extract: true,
      );
      expect(blocks.map((block) => block['text']), [
        '潮汐观察',
        '作者甲',
        '航道变化来自新的测量结果。',
        '© 原站',
      ]);
    });

    test('识别正文类、主要区域和无语义标记的长文，纯链接和短碎片回退', () {
      for (final html in [
        '<div class="entry-content"><p>全文。</p></div>',
        '<main><p>全文。</p></main>',
        '<div role="main"><p>全文。</p></div>',
      ]) {
        expect(articleBlocks(html, page, extract: true).single['text'], '全文。');
      }
      expect(
        articleBlocks(
          '<div><p>${'这是一段正文。' * 30}</p></div>',
          page,
          extract: true,
        ),
        isNotEmpty,
      );
      for (final html in [
        '',
        '<article><h1>标题</h1></article>',
        '<main><a href="/open">原文</a></main>',
        '<nav>菜单</nav>',
        '<div>404</div>',
      ]) {
        expect(articleBlocks(html, page, extract: true), isEmpty);
      }
    });

    test('登录、付费、结构化访问限制均回退到原站，隐藏内容不会进入原生正文', () {
      for (final gate in [
        '<p>请登录后继续阅读</p>',
        '<p>订阅后可查看全文</p>',
        '<span>会员专享</span>',
        '<p>Sign in to continue reading</p>',
        '<div>Subscribe to read this article</div>',
        '<div class="paywall">限阅</div>',
        '<form><input type="password"></form>',
        '<div class="pay-wall">限阅</div>',
        '<p>请 <b>登录</b> 后 <span>查看</span></p>',
        '<p>本文仅限付费用户可见</p>',
        '<p>Login to read more</p>',
        '<meta itemprop="isAccessibleForFree" content="false">',
        '<script type="application/ld+json">{"isAccessibleForFree": false}</script>',
      ]) {
        final html =
            '$gate<article><p>已有摘要及正文片段</p><div hidden>隐藏内容</div></article>';
        expect(articleBlocks(html, page, extract: true), isEmpty, reason: gate);
      }
    });

    test('超深、节点过多、过大和无效基址用格式错误提示', () {
      for (final raw in [
        '${'<div>' * 100}深层${'</div>' * 100}',
        '<br>' * 16001,
        '<p>段</p>' * 4097,
        'a' * (1024 * 1024 + 1),
      ]) {
        expect(() => articleBlocks(raw, page), throwsFormatException);
      }
      expect(
        () => articleBlocks('<p>测试</p>', Uri.parse('file:///local')),
        throwsFormatException,
      );
    });
  });
}
