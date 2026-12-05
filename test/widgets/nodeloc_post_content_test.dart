import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo_render/fluxdo_render.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_images.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';

final class _ImageAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Uint8List? imageBytes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    final bytes = imageBytes;
    return bytes == null
        ? ResponseBody.fromString('', 404)
        : ResponseBody.fromBytes(bytes, 200);
  }

  @override
  void close({bool force = false}) {}
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
);

void main() {
  final site = NodeLocSiteConfig(siteOrigin: 'https://www.nodeloc.com');

  test('正文 URL 使用 NodeLoc origin 并拒绝非 HTTP(S) scheme', () {
    expect(
      resolveNodeLocContentUrl(site, '/uploads/example.png'),
      Uri.parse('https://www.nodeloc.com/uploads/example.png'),
    );
    expect(resolveNodeLocContentUrl(site, 'javascript:alert(1)'), isNull);
    expect(
      resolveNodeLocContentUrl(site, '//evil.example/a.png'),
      Uri.parse('https://evil.example/a.png'),
    );
    expect(resolveNodeLocContentUrl(site, 'data:image/png;base64,AA'), isNull);
  });

  test('合成登录态详情中的帖子 HTML 可交给帖子渲染器', () async {
    final fixture = jsonDecode(
      await File('test/fixtures/nodeloc_authenticated_topic.json')
          .readAsString(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final post = posts.first as Map<String, dynamic>;
    final prepared = prepareNodeLocHtml(post['html'] as String, site);

    expect(prepared, contains('<p>登录态脱敏段落 1</p>'));
    expect(ParagraphParser().parse(prepared), isNotEmpty);
  });

  test('登录态实测 HTML 保留相对图片与站点表情资源', () async {
    final fixture = jsonDecode(
      await File('test/fixtures/nodeloc_authenticated_post_html.json')
          .readAsString(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final post = posts.first as Map<String, dynamic>;
    final prepared = prepareNodeLocHtml(post['html'] as String, site);
    final nodes = ParagraphParser().parse(prepared);
    final inlineImages = <ImageRun>[];
    final emojiRuns = <EmojiRun>[];
    for (final paragraph in nodes.whereType<ParagraphNode>()) {
      inlineImages.addAll(paragraph.inlines.whereType<ImageRun>());
      emojiRuns.addAll(paragraph.inlines.whereType<EmojiRun>());
    }

    expect(prepared, contains('src="https://www.nodeloc.com/uploads/'));
    expect(inlineImages, hasLength(1));
    expect(
      inlineImages.single.src,
      'https://www.nodeloc.com/uploads/original/2a/sample.png',
    );
    expect(emojiRuns, hasLength(1));
    expect(
      emojiRuns.single.url,
      'https://static.nodeloc.com/original/c9/sample.png',
    );
    expect(nodes.whereType<ParagraphNode>(), hasLength(5));
  });

  test('主题 120850 实测内容是普通链接和图片，没有媒体或 Onebox 节点', () async {
    final fixture = jsonDecode(
      await File('test/fixtures/nodeloc_topic_120850_post_html.json')
          .readAsString(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final post = posts.single as Map<String, dynamic>;
    final prepared = prepareNodeLocHtml(post['html'] as String, site);
    final nodes = ParagraphParser().parse(prepared);
    final links = <LinkRun>[];
    final images = <ImageRun>[];
    for (final paragraph in nodes.whereType<ParagraphNode>()) {
      links.addAll(paragraph.inlines.whereType<LinkRun>());
      images.addAll(paragraph.inlines.whereType<ImageRun>());
    }

    expect(nodes.whereType<IframeNode>(), isEmpty);
    expect(nodes.whereType<VideoNode>(), isEmpty);
    expect(nodes.whereType<OneboxNode>(), isEmpty);
    expect(links, hasLength(5));
    expect(
      links.map((link) => link.href),
      containsAll([
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'https://blog.cloudflare.com/post-quantum-warp',
        'https://mp.weixin.qq.com/s/Cx4glqRTxpIbUv6MiAA-9w',
        'https://github.com/buzhidao10068/fluxdo',
        'https://github.com/flutter/flutter',
      ]),
    );
    expect(images, hasLength(1));
    expect(
      images.single.src,
      'https://www.nodeloc.com/uploads/original/0c/sample.jpg',
    );
    expect(prepared, isNot(contains('<iframe')));
  });

  test('匿名详情样本覆盖实测常见块级格式和资源地址', () async {
    final fixture = jsonDecode(
      await File('test/fixtures/nodeloc_anonymous_html.json').readAsString(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final htmlByElement = {
      for (final item in posts.cast<Map<String, dynamic>>())
        item['_element'] as String: item['html'] as String,
    };

    for (final element in [
      'h2',
      'h3',
      'blockquote',
      'formatted-paragraph',
      'paragraph',
      'table',
      'ul',
      'ol',
      'pre',
      'hr',
      'image',
      'emoji',
      'hidden',
    ]) {
      expect(ParagraphParser().parse(htmlByElement[element]!), isNotEmpty);
    }
    expect(
      prepareNodeLocHtml(htmlByElement['image']!, site),
      contains('https://www.nodeloc.com/uploads/sample.jpg'),
    );
    expect(
      prepareNodeLocHtml('<p><a href="/uploads/sample.zip">附件</a></p>', site),
      contains('https://www.nodeloc.com/uploads/sample.zip'),
    );
  });

  test('主题 120859 网页正文保留视频、按钮内图片及真实附件链接', () async {
    final source = await File(
      'test/fixtures/nodeloc_topic_120859_web_body.html',
    ).readAsString();
    final prepared = prepareNodeLocHtml(source, site);
    final nodes = ParagraphParser().parse(prepared);
    final paragraphs = nodes.whereType<ParagraphNode>();
    final images = paragraphs
        .expand((paragraph) => paragraph.inlines.whereType<ImageRun>())
        .toList();
    final links = paragraphs
        .expand((paragraph) => paragraph.inlines.whereType<LinkRun>())
        .toList();

    expect(images, hasLength(1));
    expect(
      images.single.src,
      'https://static.nodeloc.com/thumb/post/0c/sample.jpg',
    );
    expect(
      images.single.lightboxUrl,
      'https://static.nodeloc.com/original/0c/sample.jpg',
    );
    final video = nodes.whereType<LazyVideoNode>().single;
    expect(video.provider, LazyVideoProvider.youtube);
    expect(video.videoId, 'dQw4w9WgXcQ');
    expect(video.url, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(links, hasLength(6));
    final attachment = Uri.parse(links.last.href);
    expect(attachment.origin, site.siteOrigin.origin);
    expect(attachment.path, '/uploads/files/93/sample.txt');
    expect(attachment.queryParameters['name'], '测试用.txt');
    final destinations = <String>[
      'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      'https://blog.cloudflare.com/post-quantum-warp',
      'https://mp.weixin.qq.com/s/Cx4glqRTxpIbUv6MiAA-9w',
      'https://github.com/buzhidao10068/fluxdo',
      'https://github.com/flutter/flutter',
    ];
    for (final (index, link) in links.take(5).indexed) {
      final uri = Uri.parse(link.href);
      expect(uri.toString(), destinations[index]);
    }
    expect(nodes.whereType<IframeNode>(), isEmpty);
    expect(nodes.whereType<OneboxNode>(), isEmpty);
    expect(prepared, isNot(contains('<button')));
  });

  test('主题 120859 API 正文保留真实视频、图片、附件和普通外链结构', () async {
    final fixture = jsonDecode(
      await File('test/fixtures/nodeloc_topic_120859_api_post_html.json')
          .readAsString(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final post = posts.single as Map<String, dynamic>;
    final prepared = prepareNodeLocHtml(post['html'] as String, site);
    final nodes = ParagraphParser().parse(prepared);
    final paragraphs = nodes.whereType<ParagraphNode>();
    final images = paragraphs
        .expand((paragraph) => paragraph.inlines.whereType<ImageRun>())
        .toList();
    final links = paragraphs
        .expand((paragraph) => paragraph.inlines.whereType<LinkRun>())
        .toList();

    final video = nodes.whereType<LazyVideoNode>().single;
    expect(video.provider, LazyVideoProvider.youtube);
    expect(video.videoId, 'dQw4w9WgXcQ');
    expect(images, hasLength(1));
    expect(
      images.single.src,
      'https://www.nodeloc.com/uploads/original/0c/0ce31ccce01779d9559b739df5423d4685d016a9.jpg',
    );
    expect(links, hasLength(6));
    final attachment = Uri.parse(links.last.href);
    expect(attachment.origin, site.siteOrigin.origin);
    expect(
      attachment.path,
      '/uploads/files/93/939c750f41b3d2a2a9e50f20edc5cb15d6748364.txt',
    );
    expect(attachment.queryParameters['name'], '测试用.txt');
    expect(nodes.whereType<IframeNode>(), isEmpty);
    expect(nodes.whereType<OneboxNode>(), isEmpty);
    expect(prepared, isNot(contains('<iframe')));
  });

  test('主题 120682 网页第 5 楼保留 Onebox 占位链接与语义标记', () async {
    final source = await File(
      'test/fixtures/nodeloc_topic_120682_web_post_5.html',
    ).readAsString();
    final nodes = ParagraphParser().parse(prepareNodeLocHtml(source, site));
    final link = nodes
        .whereType<ParagraphNode>()
        .expand((paragraph) => paragraph.inlines.whereType<LinkRun>())
        .single;

    expect(link.href, 'https://www.nodeloc.com/t/120210');
    expect(link.isOneboxLink, isTrue);
    expect(nodes.whereType<OneboxNode>(), isEmpty);
  });

  test('图片按钮过滤危险原图地址并保留多张图片', () {
    final prepared = prepareNodeLocHtml(
      '<figure class="pic"><button class="pic-open" onclick="run()">'
      '<img src="/uploads/first.png" data-full="javascript:run()">'
      '<img src="/uploads/second.png" data-full="/uploads/full.png">'
      '<script>secret()</script><span>查看大图</span></button></figure>'
      '<button><img src="/uploads/unrelated.png"></button>',
      site,
    );
    final images = ParagraphParser()
        .parse(prepared)
        .whereType<ParagraphNode>()
        .expand((paragraph) => paragraph.inlines.whereType<ImageRun>())
        .toList();

    expect(images, hasLength(2));
    final imagesBySource = {for (final image in images) image.src: image};
    final firstImage =
        imagesBySource['https://www.nodeloc.com/uploads/first.png'];
    final secondImage =
        imagesBySource['https://www.nodeloc.com/uploads/second.png'];
    expect(firstImage, isNotNull);
    expect(firstImage!.lightboxUrl, isNull);
    expect(secondImage, isNotNull);
    expect(
      secondImage!.lightboxUrl,
      'https://www.nodeloc.com/uploads/full.png',
    );
    expect(prepared, isNot(contains('onclick')));
    expect(prepared, isNot(contains('secret()')));
    expect(prepared, isNot(contains('查看大图')));
    expect(prepared, isNot(contains('unrelated.png')));
  });

  test('清理主动标签和危险属性，同时保留常见正文结构', () {
    final prepared = prepareNodeLocHtml(
      '<p onclick="run()">文字 <strong>加粗</strong></p>'
      '<script>secret()</script><iframe srcdoc="unsafe"></iframe>'
      '<a href="javascript:alert(1)">坏链接</a>'
      '<img src="/uploads/image.png" onerror="run()">'
      '<iframe data-src="//evil.example/embed"></iframe>',
      site,
    );

    expect(prepared, contains('<strong>加粗</strong>'));
    expect(prepared, contains('https://www.nodeloc.com/uploads/image.png'));
    expect(prepared, isNot(contains('script')));
    expect(prepared, isNot(contains('onclick')));
    expect(prepared, isNot(contains('onerror')));
    expect(prepared, isNot(contains('javascript:')));
    expect(prepared, isNot(contains('srcdoc')));
    expect(prepared, contains('https://evil.example/embed'));
  });

  test('渲染器解析常见格式及合成嵌入媒体地址', () {
    final nodes = ParagraphParser().parse(
      prepareNodeLocHtml(
        '<h2>标题</h2><blockquote><p>引用</p></blockquote>'
        '<table><thead><tr><th>列</th></tr></thead>'
        '<tbody><tr><td>值</td></tr></tbody></table>'
        '<ul><li>列表项</li></ul><ol><li>步骤</li></ol>'
        '<pre><code>print(1)</code></pre>'
        '<div class="spoiler">隐藏说明</div>'
        '<iframe data-src="/embed/sample" title="嵌入"></iframe>'
        '<div class="video-placeholder-container" '
        'data-video-src="/uploads/sample.mp4" '
        'data-thumbnail-src="/uploads/poster.jpg"></div>'
        '<aside class="onebox" data-onebox-src="/topics/42">'
        '<h3><a href="/topics/42">主题卡片</a></h3></aside>',
        site,
      ),
    );

    expect(nodes.whereType<HeadingNode>(), hasLength(1));
    expect(nodes.whereType<BlockquoteNode>(), hasLength(1));
    expect(nodes.whereType<TableNode>(), hasLength(1));
    expect(nodes.whereType<ListNode>(), hasLength(2));
    expect(nodes.whereType<CodeBlockNode>(), hasLength(1));
    expect(
      nodes.whereType<IframeNode>().single.src,
      'https://www.nodeloc.com/embed/sample',
    );
    expect(
      nodes.whereType<VideoNode>().single.src,
      'https://www.nodeloc.com/uploads/sample.mp4',
    );
    expect(
      nodes.whereType<VideoNode>().single.poster,
      'https://www.nodeloc.com/uploads/poster.jpg',
    );
    expect(
      nodes.whereType<OneboxNode>().single.url,
      'https://www.nodeloc.com/topics/42',
    );
    expect(nodes.whereType<SpoilerBlockNode>(), hasLength(1));
    expect(
      (nodes.whereType<SpoilerBlockNode>().single.children.single
              as ParagraphNode)
          .inlines
          .whereType<TextRun>()
          .map((run) => run.text),
      contains('隐藏说明'),
    );
  });

  testWidgets('媒体成功加载使用 NodeLoc 图片会话', (tester) async {
    final adapter = _ImageAdapter()..imageBytes = _png;
    final session = NodeLocSession(site);
    final images = NodeLocImages(session, adapter: adapter);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NodeLocPostContent(
            site: site,
            images: images,
            html: '<p><img src="/uploads/sample.png"></p>',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(adapter.requests.single.uri.path, '/uploads/sample.png');
    expect(find.byType(Image), findsOneWidget);

    images.close(force: true);
    session.dispose();
  });

  testWidgets('主题 120859 API 正文能显示图片及视频卡片并滚动到附件', (tester) async {
    final fixture = jsonDecode(
      File('test/fixtures/nodeloc_topic_120859_api_post_html.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final posts = fixture['posts'] as List<dynamic>;
    final source = (posts.single as Map<String, dynamic>)['html'] as String;
    final adapter = _ImageAdapter()..imageBytes = _png;
    final session = NodeLocSession(site);
    final images = NodeLocImages(session, adapter: adapter);
    final scroll = ScrollController();
    addTearDown(() {
      scroll.dispose();
      images.close(force: true);
      session.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: NodeLocPostContent(site: site, images: images, html: source),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(adapter.requests.single.uri.host, 'www.nodeloc.com');
    expect(
      adapter.requests.single.uri.path,
      '/uploads/original/0c/0ce31ccce01779d9559b739df5423d4685d016a9.jpg',
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is CachedParagraphText &&
                widget.result.span.toPlainText().contains('测试用.txt'),
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('混合正文和媒体失败时显示占位且不泄漏 HTML', (tester) async {
    final adapter = _ImageAdapter();
    final session = NodeLocSession(site);
    final images = NodeLocImages(session, adapter: adapter);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NodeLocPostContent(
              site: site,
              images: images,
              html:
                  '<p>匿名 <em>段落</em></p>'
                  '<blockquote><p>引用内容</p></blockquote>'
                  '<p><a href="/topics/9">主题链接</a></p>'
                  '<p><img src="/uploads/missing.png" alt="缺失图片"></p>'
                  '<script>must not appear</script>'
                  '<x-unknown>未知内容可读</x-unknown>',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final renderedText = tester
        .widgetList<CachedParagraphText>(find.byType(CachedParagraphText))
        .map((paragraph) => paragraph.result.span.toPlainText())
        .join();
    expect(renderedText, contains('匿名'));
    expect(renderedText, contains('引用内容'));
    expect(renderedText, contains('未知内容可读'));
    expect(find.textContaining('must not appear'), findsNothing);
    expect(find.textContaining('<p>'), findsNothing);
    expect(adapter.requests.single.uri.path, '/uploads/missing.png');

    images.close(force: true);
    session.dispose();
  });
}
