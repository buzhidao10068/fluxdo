import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_reply_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions options) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);
  @override
  void close({bool force = false}) {}
}

NodeLocTopicDetail _detail({bool? reply = true, bool closed = false}) =>
    NodeLocTopicDetail.fromJson({
      'topic': {'id': 42, 'closed': closed},
      'posts': [],
      'permissions': {'reply': reply},
      'next_after': 15,
    });

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 8, bearerToken: 'token');
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  test('普通与楼层回复只发送 JSON 合同字段，解码返回帖子', () async {
    final requests = <RequestOptions>[];
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        final number = requests.length + 1;
        return ResponseBody.fromString(
          jsonEncode({
            'post': {
              'id': 100 + number,
              'post_number': number,
              'reply_to_post_number': number == 2 ? null : 1,
              'html': '<p>reply</p>',
            },
            'held': false,
          }),
          201,
        );
      }),
    );
    final service = NodeLocReplyService(transport);
    final ordinary = await service.create(detail: _detail(), raw: 'raw');
    final targeted = await service.create(
      detail: _detail(),
      raw: 'targeted',
      replyToPostNumber: 1,
    );
    expect(requests.map((request) => request.uri.path), [
      '/api/v1/topics/42/posts',
      '/api/v1/topics/42/posts',
    ]);
    expect(jsonDecode(requests[0].data as String), {'raw': 'raw'});
    expect(jsonDecode(requests[1].data as String), {
      'raw': 'targeted',
      'reply_to_post_number': 1,
    });
    expect(ordinary.post?.postNumber, 2);
    expect(ordinary.post?.replyToPostNumber, isNull);
    expect(targeted.post?.replyToPostNumber, 1);
  });

  test('权限缺失或关闭主题不提交，held 可以不带帖子', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        calls++;
        return ResponseBody.fromString('{"held":true}', 201);
      }),
    );
    final service = NodeLocReplyService(transport);
    await expectLater(
      service.create(detail: _detail(reply: null), raw: 'x'),
      throwsA(isA<NodeLocReplyDeniedException>()),
    );
    await expectLater(
      service.create(detail: _detail(reply: false), raw: 'x'),
      throwsA(isA<NodeLocReplyDeniedException>()),
    );
    await expectLater(
      service.create(detail: _detail(closed: true), raw: 'x'),
      throwsA(isA<NodeLocReplyDeniedException>()),
    );
    expect((await service.create(detail: _detail(), raw: 'x')).held, isTrue);
    expect(calls, 1);
  });

  test('没有帖子且非 held 属于协议错误；字段拒绝可见且不自动重试', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        calls++;
        if (calls == 1) return ResponseBody.fromString('{}', 201);
        return ResponseBody.fromString(
          '{"error":{"fields":{"raw":"invalid"}}}',
          422,
        );
      }),
    );
    final service = NodeLocReplyService(transport);
    await expectLater(
      service.create(detail: _detail(), raw: 'x'),
      throwsA(isA<NodeLocProtocolException>()),
    );
    await expectLater(
      service.create(detail: _detail(), raw: 'x'),
      throwsA(
        isA<NodeLocApiException>().having((e) => e.fields, 'fields', {
          'raw': 'invalid',
        }),
      ),
    );
    expect(calls, 2);
  });

  test('旧会话范围在请求前被拒绝', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        calls++;
        return ResponseBody.fromString('{}', 201);
      }),
    );
    final oldScope = session.scope;
    session.setAnonymous();
    await expectLater(
      NodeLocReplyService(transport)
          .create(detail: _detail(), raw: 'x', scope: oldScope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(calls, 0);
  });

  test('匿名和空正文不发送回复请求', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        calls++;
        return ResponseBody.fromString('{"held":true}', 201);
      }),
    );
    final service = NodeLocReplyService(transport);
    await expectLater(
      service.create(detail: _detail(), raw: '   '),
      throwsArgumentError,
    );
    session.setAnonymous();
    await expectLater(
      service.create(detail: _detail(), raw: 'x'),
      throwsStateError,
    );
    expect(calls, 0);
  });

  test('429 透传等待时间且不重试；超时也不自动重发', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        calls++;
        if (calls == 1) {
          return ResponseBody.fromString(
            '{"error":{"code":"rate_limited"}}',
            429,
            headers: {
              'retry-after': ['30'],
            },
          );
        }
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }),
    );
    final service = NodeLocReplyService(transport);
    await expectLater(
      service.create(detail: _detail(), raw: 'x'),
      throwsA(
        isA<NodeLocApiException>().having(
          (error) => error.retryAfter,
          'retryAfter',
          const Duration(seconds: 30),
        ),
      ),
    );
    expect(calls, 1);
    await expectLater(
      service.create(detail: _detail(), raw: 'x'),
      throwsA(isA<NodeLocTransportException>()),
    );
    expect(calls, 2);
  });

  test('请求中切换账号后拒收成功回复', () async {
    final started = Completer<void>();
    final response = Completer<ResponseBody>();
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        calls++;
        started.complete();
        return response.future;
      }),
    );
    final pending = NodeLocReplyService(transport)
        .create(detail: _detail(), raw: 'x');
    final rejected = expectLater(
      pending,
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await started.future;
    session.setAccount(userId: 9, bearerToken: 'new-token');
    response.complete(ResponseBody.fromString('{"held":true}', 201));
    await rejected;
    expect(calls, 1);
  });
}
