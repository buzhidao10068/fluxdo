import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_message.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_messages_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_messages_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocMessagesService service;
  late NodeLocApiTransport transport;
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'fixture-token');
    adapter = AuthAdapter((_) => authReply({'messages': []}));
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    service = NodeLocMessagesService(transport);
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  test('会话分页传递双游标，按会话 ID 合并总览中的提前未读项', () async {
    const cursor = NodeLocDirectCursor('2026-11-29T08:30:00Z', 17);
    adapter.respond = (request) => authReply(
      request.uri.path.endsWith('/chat')
          ? {
              'directs': [
                {'id': 17, 'with': 'alex'},
                {'id': 18, 'with': 'lee'},
              ],
              'directs_next': cursor.query,
            }
          : {
              'conversations': [
                {'id': 18, 'with': 'lee'},
                {'id': 19, 'with': 'sam'},
              ],
              'next': null,
            },
    );
    final controller = NodeLocDirectsController(service);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.error, isNull);
    expect(controller.items.map((item) => item.id), [17, 18, 19]);
    expect(controller.hasMore, isFalse);
    expect(adapter.requests.last.uri.path, '/api/v1/messages');
    expect(adapter.requests.last.uri.queryParameters, {
      'limit': '30',
      'before': cursor.before,
      'before_id': '17',
    });
    await controller.loadMore();
    expect(adapter.requests.length, 2);
  });

  test('拒绝缺少一项或时间无效的会话游标', () {
    const cursor = NodeLocDirectCursor('2026-11-29T08:30:00Z', 17);
    expect(
      () => NodeLocDirectCursor.parse({'before': cursor.before}),
      throwsFormatException,
    );
    expect(
      () => NodeLocDirectCursor.parse({'before': 'invalid', 'before_id': 17}),
      throwsFormatException,
    );
  });

  test('空会话按编码后的用户名读取且 read=0，发送只提交 raw', () async {
    var reads = 0;
    adapter.respond = (request) {
      if (request.method == 'GET') {
        reads++;
        return authReply({
          if (reads > 1) 'conversation_id': 42,
          'messages': [],
        });
      }
      return authReply({
        'message': {
          'id': 31,
          'from_me': true,
          'sender': 'sam',
          'html': '<p>hello</p>',
          'created_at': '2026-11-29T08:31:00Z',
        },
      }, 201);
    };
    final scope = session.scope;
    final empty = await service.read('a b', scope: scope);
    expect(empty.messages, isEmpty);
    expect(empty.conversationId, isNull);
    expect(adapter.requests.first.uri.queryParameters['read'], '0');
    expect(
      Uri.decodeComponent(adapter.requests.first.uri.pathSegments.last),
      'a b',
    );

    final sent = await service.send('a b', 'hello', scope: scope);
    expect(sent.id, 31);
    expect(jsonDecode(adapter.requests.last.data as String), {'raw': 'hello'});
    expect(adapter.requests.last.method, 'POST');
    final established = await service.read('a b', scope: scope);
    expect(established.messages, isEmpty);
    expect(established.conversationId, 42);
  });

  test('会话切换后拒绝旧身份请求', () async {
    final scope = session.scope;
    session.setAnonymous();
    await expectLater(
      service.overview(scope: scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(adapter.requests, isEmpty);
  });

  test('空白和超长正文均不发请求', () async {
    for (final raw in ['', '   ', List.filled(10001, '字').join()]) {
      await expectLater(
        service.send('alex', raw, scope: session.scope),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('首次发送不把消息 ID 当成会话 ID，重复点击只发送一次', () async {
    final controller = NodeLocDirectMessagesController(service, 'alex');
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.loaded, isTrue);
    expect(controller.messages, isEmpty);
    final response = Completer<ResponseBody>();
    adapter.respond = (_) => response.future;
    final sending = controller.send('hello');
    expect(await controller.send('hello'), isFalse);
    response.complete(authReply({'message': _message(102)}, 201));
    expect(await sending, isTrue);
    expect(controller.messages.single.id, 102);
    expect(controller.conversationId, isNull);
    expect(
      adapter.requests.where((request) => request.method == 'POST').length,
      1,
    );
  });

  test('消息按 ID 升序去重并保留删除、系统和引用语义', () async {
    adapter.respond = (_) => authReply({
      'conversation_id': 17,
      'messages': [
        {..._message(103), 'event': 'joined'},
        {..._message(102), 'deleted': true, 'html': ''},
        {
          ..._message(101),
          'reply': {'id': 96, 'sender': 'alex', 'excerpt': '原文'},
        },
        _message(103),
      ],
    });
    final controller = NodeLocDirectMessagesController(service, 'alex');
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.conversationId, 17);
    expect(controller.messages.map((item) => item.id), [101, 102, 103]);
    expect(controller.messages.first.reply?.id, 96);
    expect(controller.messages[1].deleted, isTrue);
    expect(
      NodeLocMessage.fromJson({..._message(103), 'event': 'joined'}).event,
      'joined',
    );
  });

  for (final failure in [
    (403, 'blocked'),
    (403, 'silenced'),
    (404, 'not_found'),
    (429, 'rate_limited'),
  ]) {
    test('发送遇到 ${failure.$1} ${failure.$2} 保留已有消息且不自动重发', () async {
      adapter.respond = (_) => authReply({
        'conversation_id': 17,
        'messages': [_message(101)],
      });
      final controller = NodeLocDirectMessagesController(service, 'alex');
      addTearDown(controller.dispose);
      await controller.refresh();
      adapter.respond = (_) => ResponseBody.fromString(
        jsonEncode({
          'error': {'code': failure.$2},
        }),
        failure.$1,
        headers: {
          'retry-after': ['60'],
        },
      );
      expect(await controller.send('正文'), isFalse);
      expect(controller.messages.single.id, 101);
      expect((controller.error as NodeLocApiException).code, failure.$2);
      expect(adapter.requests.length, 2);
      if (failure.$1 == 429) {
        expect(controller.canRequest, isFalse);
        expect(controller.retryAfter, const Duration(seconds: 60));
        expect(await controller.send('正文'), isFalse);
        expect(adapter.requests.length, 2);
      }
    });
  }

  test('页面销毁后迟到的读取结果不能恢复控制器内容', () async {
    final entered = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (_) {
      entered.complete();
      return response.future;
    };
    final controller = NodeLocDirectMessagesController(service, 'alex');
    final loading = controller.refresh();
    await entered.future;
    controller.dispose();
    response.complete(authReply({
      'conversation_id': 17,
      'messages': [_message(101)],
    }));
    await loading;
    expect(controller.messages, isEmpty);
    expect(controller.conversationId, isNull);
    expect(controller.loaded, isFalse);
    expect(controller.error, isNull);
    expect(await controller.send('销毁后正文'), isFalse);
    expect(adapter.requests.length, 1);
  });

  test('退出会清除已展示内容，迟到的发送结果不能恢复内容或继续写入', () async {
    adapter.respond = (_) => authReply({
      'conversation_id': 17,
      'messages': [_message(101)],
    });
    final controller = NodeLocDirectMessagesController(service, 'alex');
    addTearDown(controller.dispose);
    await controller.refresh();
    final entered = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (_) {
      entered.complete();
      return response.future;
    };
    final sending = controller.send('旧账号正文');
    await entered.future;
    session.setAnonymous();
    expect(controller.messages, isEmpty);
    expect(controller.conversationId, isNull);
    expect(controller.invalidated, isTrue);
    session.setAccount(userId: 43, bearerToken: 'fixture-token');
    response.complete(authReply({'message': _message(102)}, 201));
    expect(await sending, isFalse);
    expect(await controller.send('旧账号正文'), isFalse);
    await controller.refresh();
    expect(controller.messages, isEmpty);
    expect(adapter.requests.length, 2);
  });
}

Map<String, Object?> _message(int id) => {
  'id': id,
  'from_me': true,
  'sender': 'sam',
  'html': '<p>hello</p>',
  'created_at': '2026-11-29T08:31:00Z',
};
