import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_images.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_videos_service.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:fluxdo_render/fluxdo_render.dart';
import 'package:material_ui/material_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../support/url_launcher_test_platform.dart';

class _Adapter implements HttpClientAdapter {
  final responses = <Completer<String>>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream, [
    Future<void>? cancelFuture,
  ]) async {
    final response = Completer<String>();
    responses.add(response);
    return ResponseBody.fromString(await response.future, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/nodeloc_uploaded_video.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final raw = fixture['video'] as Map<String, dynamic>;
  late NodeLocSession session;
  late NodeLocImages images;
  late NodeLocApiTransport transport;
  late NodeLocVideosService videos;
  late _Adapter adapter;
  late TestUrlLauncher launcher;
  late UrlLauncherPlatform oldLauncher;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production);
    images = NodeLocImages(session);
    adapter = _Adapter();
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    videos = NodeLocVideosService(transport);
    oldLauncher = UrlLauncherPlatform.instance;
    launcher = TestUrlLauncher();
    UrlLauncherPlatform.instance = launcher;
  });
  tearDown(() {
    images.close(force: true);
    transport.close();
    session.dispose();
    UrlLauncherPlatform.instance = oldLauncher;
  });
  Widget body([String? source]) => MaterialApp(
    home: Scaffold(
      body: NodeLocPostContent(
        html: source ?? fixture['html'] as String,
        site: session.site,
        images: images,
        videos: videos,
      ),
    ),
  );

  testWidgets('点击真实上传卡片才查询，重复点击合并，外部打开 HLS', (tester) async {
    await tester.pumpWidget(body());
    final render = tester.widget<FluxdoRender>(find.byType(FluxdoRender));
    expect(
      render.parsedNodes!.whereType<LazyVideoNode>().single.url,
      videos.endpoint(raw['sha1'] as String).toString(),
    );
    expect(adapter.responses, isEmpty);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    expect(adapter.responses, hasLength(1));
    adapter.responses.single.complete(jsonEncode(fixture));
    await tester.pumpAndSettle();
    expect(launcher.opened, [raw['hls_url']]);
  });

  for (final change in ['account', 'content', 'service', 'dispose']) {
    testWidgets('请求未结束时 $change 变化不会打开旧视频', (tester) async {
      await tester.pumpWidget(body());
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();
      expect(adapter.responses, hasLength(1));
      if (change == 'account') {
        session.setAccount(userId: 2, bearerToken: 'new-token');
      } else if (change == 'service') {
        videos = NodeLocVideosService(transport);
        await tester.pumpWidget(body());
      } else {
        await tester.pumpWidget(
          change == 'content' ? body('<p>新正文</p>') : const SizedBox.shrink(),
        );
      }
      adapter.responses.single.complete(jsonEncode(fixture));
      await tester.pumpAndSettle();
      expect(launcher.opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('请求失败保留卡片，再次点击可重试', (tester) async {
    await tester.pumpWidget(body());
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    adapter.responses.single.completeError(const SocketException('连接中断'));
    await tester.pumpAndSettle();
    expect(launcher.opened, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    expect(adapter.responses, hasLength(2));
    adapter.responses.last.complete(jsonEncode(fixture));
    await tester.pumpAndSettle();
    expect(launcher.opened, [raw['hls_url']]);
  });

  testWidgets('转码中允许再次点击查询，旧 data-src 视频无需详情请求', (tester) async {
    await tester.pumpWidget(body());
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    adapter.responses.single.complete(
      jsonEncode({
        'video': {...raw, 'status': 'processing'},
      }),
    );
    await tester.pumpAndSettle();
    expect(launcher.opened, isEmpty);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    expect(adapter.responses, hasLength(2));
    adapter.responses.last.complete(jsonEncode(fixture));
    await tester.pumpAndSettle();
    expect(launcher.opened, [raw['hls_url']]);
    await tester.pumpWidget(
      body(
        '<div class="video-embed" data-provider="upload" '
        'data-src="/uploads/old.mp4"></div>',
      ),
    );
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();
    expect(adapter.responses, hasLength(2));
    expect(launcher.opened.last, 'https://www.nodeloc.com/uploads/old.mp4');
  });
}
