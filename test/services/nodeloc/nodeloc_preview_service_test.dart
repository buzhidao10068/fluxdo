import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_preview_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 9, bearerToken: 'token');
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  test('登录 POST 只发送 raw 并解析相对资源 HTML', () async {
    final adapter = _Adapter(
      (request) async => ResponseBody.fromString(
        jsonEncode({'html': '<p><img src="/uploads/image.png"></p>'}),
        200,
      ),
    );
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    final html = await NodeLocPreviewService(transport)
        .preview(raw: 'hello **world**');
    expect(html, '<p><img src="/uploads/image.png"></p>');
    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/preview');
    expect(jsonDecode(request.data as String), {'raw': 'hello **world**'});
    expect(request.headers['authorization'], 'Bearer token');
  });

  test('缺失 html 视为协议错误', () async {
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async => ResponseBody.fromString('{}', 200)),
    );
    await expectLater(
      NodeLocPreviewService(transport).preview(raw: 'body'),
      throwsA(isA<NodeLocProtocolException>()),
    );
  });

  test('未登录时不发请求，会话切换时丢弃响应', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    final adapter = _Adapter((_) {
      started.complete();
      return pending.future;
    });
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    session.setAnonymous();
    await expectLater(
      NodeLocPreviewService(transport).preview(raw: 'body'),
      throwsStateError,
    );
    expect(adapter.requests, isEmpty);

    session.setAccount(userId: 10, bearerToken: 'new-token');
    final requestScope = session.scope;
    final response = NodeLocPreviewService(transport)
        .preview(raw: 'body', scope: requestScope);
    await started.future;
    session.setAnonymous();
    pending.complete(ResponseBody.fromString('{"html":"<p>old</p>"}', 200));
    await expectLater(response, throwsA(isA<NodeLocStaleSessionException>()));
    expect(adapter.requests, hasLength(1));
  });
}
