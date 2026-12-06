import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_video.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_videos_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<Object?> Function() respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    return ResponseBody.fromString(jsonEncode(await respond()), 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/nodeloc_uploaded_video.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final raw = fixture['video'] as Map<String, dynamic>;
  final id = raw['sha1'] as String;
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late NodeLocVideosService service;
  late _Adapter adapter;

  setUp(() {
    session = NodeLocSession(
      NodeLocSiteConfig(
        siteOrigin: 'https://community.example',
        apiOrigin: 'https://api.example',
      ),
    );
    adapter = _Adapter(() async => fixture);
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    service = NodeLocVideosService(transport);
  });
  tearDown(() {
    transport.close();
    session.dispose();
  });

  test('真实视频响应保留尺寸、封面及地址，详情仅请求配置 API', () async {
    session.setAccount(userId: 1, bearerToken: 'test-token');
    final video = await service.detail(id);
    expect(video.width, 792);
    expect(video.height, 66);
    expect(video.duration, 3);
    expect(video.posterUrl, raw['poster_url']);
    expect(video.hlsFallbackUrl, raw['hls_fallback_url']);
    expect(service.playbackUri(video).toString(), raw['hls_url']);
    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.toString(), 'https://api.example/api/v1/videos/$id');
    expect(
      request.headers[HttpHeaders.authorizationHeader],
      'Bearer test-token',
    );
    expect(request.followRedirects, isFalse);
  });

  test('缺失或不安全主地址使用网站 origin 的响应回退地址', () {
    for (final primary in [
      null,
      '',
      'javascript:alert(1)',
      'https://user:pass@cdn.example/video',
    ]) {
      final video = NodeLocVideo.fromJson({
        'video': {...raw, 'hls_url': primary},
      });
      expect(
        service.playbackUri(video).toString(),
        'https://community.example${raw['hls_fallback_url']}',
      );
    }
    expect(
      service.playbackUri(
        NodeLocVideo.fromJson({
          'video': {
            ...raw,
            'hls_url': null,
            'hls_fallback_url': 'data:text/plain,test',
          },
        }),
      ),
      isNull,
    );
  });

  test('非 ready 状态和缺失播放地址不生成猜测地址', () {
    for (final status in ['processing', 'failed', 'future-status']) {
      expect(
        service.playbackUri(
          NodeLocVideo.fromJson({
            'video': {...raw, 'status': status},
          }),
        ),
        isNull,
      );
    }
    expect(
      service.playbackUri(
        NodeLocVideo.fromJson({
          'video': {'sha1': id, 'status': 'ready'},
        }),
      ),
      isNull,
    );
    for (final malformed in [
      null,
      {},
      {'video': {}},
      {'video': []},
    ]) {
      expect(() => NodeLocVideo.fromJson(malformed), throwsFormatException);
    }
  });

  test('非法 ID 不发请求，响应 ID 不匹配拒绝返回', () async {
    await expectLater(service.detail('../topics/1'), throwsArgumentError);
    expect(adapter.requests, isEmpty);
    await expectLater(
      service.detail('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
      throwsFormatException,
    );
  });

  test('账号切换后不返回旧视频详情', () async {
    final response = Completer<Object?>();
    transport.close();
    adapter = _Adapter(() => response.future);
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    service = NodeLocVideosService(transport);
    final pending = service.detail(id);
    final check = expectLater(
      pending,
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await Future<void>.delayed(Duration.zero);
    session.setAccount(userId: 2, bearerToken: 'other-token');
    response.complete(fixture);
    await check;
  });
}
