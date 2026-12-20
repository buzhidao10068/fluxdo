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

  test('频道和群聊总览解析字段，消息分页并发送 reply_to', () async {
    adapter.respond = (request) {
      if (request.method == 'GET' && request.uri.path.endsWith('/chat')) {
        return authReply({
          'channels': [
            {
              'id': 5611,
              'slug': 'chit-chat',
              'name': '吹水群',
              'description': '',
              'joined': true,
              'staff_only': false,
              'unread_count': 3,
              'muted': true,
              'last_message_at': '2026-12-19T17:42:43.229266+08:00',
            },
          ],
          'groups': [
            {
              'id': 61,
              'name': '测试群聊',
              'member_count': 2,
              'members': ['alex', 'sam'],
            },
          ],
          'directs': [],
        });
      }
      if (request.method == 'GET') {
        return authReply({
          'conversation_id': 5611,
          'last_read_id': 110968,
          'next_before': 110552,
          'messages': [_message(101)],
        });
      }
      return authReply({'message': _message(102)}, 201);
    };
    final overview = await service.chatOverview(scope: session.scope);
    expect(overview.channels.single.name, '吹水群');
    expect(overview.channels.single.unreadCount, 3);
    expect(overview.groups.single.name, '测试群聊');
    expect(overview.groups.single.joined, isTrue);
    final page = await service.readChat(5611, scope: session.scope);
    expect(page.nextBefore, 110552);
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/chat/channels/5611/messages',
    );
    expect(adapter.requests.last.uri.queryParameters, {
      'limit': '30',
      'read': '0',
    });
    await service.readChat(5611, after: 110960, scope: session.scope);
    expect(adapter.requests.last.uri.queryParameters, {
      'limit': '100',
      'read': '0',
      'after': '110960',
    });
    await service.readChat(5611, before: 110552, scope: session.scope);
    expect(adapter.requests.last.uri.queryParameters, {
      'limit': '30',
      'read': '0',
      'before': '110552',
    });
    final sent = await service.sendChat(
      5611,
      '回复',
      replyTo: 101,
      scope: session.scope,
    );
    expect(sent.id, 102);
    expect(jsonDecode(adapter.requests.last.data as String), {
      'raw': '回复',
      'reply_to': 101,
    });
  });

  test('总览请求 nodes=1，同名公共频道与节点群分别保留，换号清空节点群', () async {
    adapter.respond = (_) => authReply({
      'directs': [],
      'channels': [
        {'id': 5611, 'slug': 'chit-chat', 'name': '吹水群', 'joined': true},
      ],
      'nodes': [_node()],
    });
    final controller = NodeLocDirectsController(service);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(adapter.requests.single.uri.queryParameters, {'nodes': '1'});
    expect(controller.channels.single.id, 5611);
    expect(controller.nodes.single.id, 17472);
    expect(controller.nodes.single.kind, NodeLocChatKind.node);
    expect(controller.nodes.single.joined, isTrue);
    expect(controller.nodes.single.muted, isTrue);
    session.setAnonymous();
    expect(controller.nodes, isEmpty);
    expect(controller.channels, isEmpty);
  });

  test('节点群先读详情再使用详情 ID 分页、引用发送，不使用总览 ID', () async {
    adapter.respond = (request) {
      if (request.uri.path.endsWith('/chat/nodes/chit-chat')) {
        return authReply({..._node(), 'id': 18000});
      }
      if (request.method == 'POST') {
        return authReply({'message': _message(102)}, 201);
      }
      return authReply({
        'messages': [_message(101)],
        'next_before': 101,
      });
    };
    final controller = NodeLocChatController(service, _nodeConversation());
    addTearDown(controller.dispose);
    expect(controller.canCompose, isFalse);
    expect(await controller.send('还没取详情'), isFalse);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.canCompose, isTrue);
    expect(adapter.requests.first.uri.path, '/api/v1/chat/nodes/chit-chat');
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/chat/channels/18000/messages',
    );
    await controller.loadMore();
    expect(adapter.requests.last.uri.queryParameters['before'], '101');
    controller.replyTo = 101;
    expect(await controller.send('节点群回复'), isTrue);
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/chat/channels/18000/messages',
    );
    expect(jsonDecode(adapter.requests.last.data as String), {
      'raw': '节点群回复',
      'reply_to': 101,
    });
    expect(controller.replyTo, isNull);
  });

  for (final deny in [
    'not_member',
    'read_only',
    'muted',
    'managers',
    'new_member',
    'future_reason',
  ]) {
    test('节点群详情限制 $deny 时可读但不能发送，禁言到期不在客户端自行解禁', () async {
      adapter.respond = (request) => authReply(
        request.uri.path.contains('/chat/nodes/')
            ? {..._node(), 'deny': deny, 'deny_until': '2020-01-01T00:00:00Z'}
            : {
                'messages': [_message(101)],
              },
      );
      final controller = NodeLocChatController(service, _nodeConversation());
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.error, isNull);
      expect(controller.loaded, isTrue);
      expect(controller.messages.single.id, 101);
      expect(controller.canCompose, isFalse);
      expect(await controller.send('正文'), isFalse);
      expect(adapter.requests.length, 2);
    });
  }

  test('节点群详情缺少成员资格时不按总览资格发送', () async {
    adapter.respond = (request) => authReply(
      request.uri.path.contains('/chat/nodes/')
          ? {..._node(), 'member': false}
          : {'messages': []},
    );
    final controller = NodeLocChatController(service, _nodeConversation());
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.conversation.joined, isFalse);
    expect(await controller.send('正文'), isFalse);
    expect(adapter.requests.length, 2);
  });

  test('节点详情失败清除旧权限与历史，重试成功后才恢复发送', () async {
    final controller = NodeLocChatController(service, _nodeConversation());
    addTearDown(controller.dispose);
    void allow() {
      adapter.respond = (request) => authReply(
        request.uri.path.contains('/chat/nodes/')
            ? _node()
            : {
                'messages': [_message(101)],
                'next_before': 101,
              },
      );
    }

    allow();
    await controller.refresh();
    expect(controller.canCompose, isTrue);
    controller.replyTo = 101;
    adapter.respond = (_) => authReply({
      'error': {'code': 'not_found'},
    }, 404);
    await controller.refresh();
    expect(controller.error, isA<NodeLocApiException>());
    expect(controller.permissionsReady, isFalse);
    expect(controller.messages, isEmpty);
    expect(controller.replyTo, isNull);
    expect(controller.loaded, isFalse);
    expect(controller.hasMore, isFalse);
    expect(await controller.send('正文'), isFalse);
    expect(adapter.requests.length, 3);
    allow();
    await controller.refresh();
    expect(controller.canCompose, isTrue);
    expect(controller.error, isNull);
    adapter.respond = (request) => authReply(
      request.uri.path.contains('/chat/nodes/')
          ? {..._node(), 'deny': 'read_only'}
          : {
              'messages': [_message(101)],
            },
    );
    await controller.refresh();
    expect(controller.canCompose, isFalse);
    expect(await controller.send('正文'), isFalse);
  });

  test('节点群发送被拒绝后须刷新权限才能继续发送', () async {
    adapter.respond = (request) => authReply(
      request.uri.path.contains('/chat/nodes/') ? _node() : {'messages': []},
    );
    final controller = NodeLocChatController(service, _nodeConversation());
    addTearDown(controller.dispose);
    await controller.refresh();
    adapter.respond = (_) => authReply({
      'error': {'code': 'forbidden'},
    }, 403);
    expect(await controller.send('正文'), isFalse);
    expect(controller.canCompose, isFalse);
    expect(await controller.send('重试'), isFalse);
    expect(adapter.requests.length, 3);
  });

  test('节点详情迟到且身份已变化时不继续读取消息或恢复权限', () async {
    final entered = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (_) {
      entered.complete();
      return response.future;
    };
    final controller = NodeLocChatController(service, _nodeConversation());
    addTearDown(controller.dispose);
    final loading = controller.refresh();
    await entered.future;
    expect(controller.canCompose, isFalse);
    session.setAccount(userId: 43, bearerToken: 'account-b');
    response.complete(authReply(_node()));
    await loading;
    expect(controller.loaded, isFalse);
    expect(controller.canCompose, isFalse);
    expect(controller.messages, isEmpty);
    expect(adapter.requests.length, 1);
  });

  test('频道正文上限为 4000 字符且无效正文不发请求', () async {
    for (final raw in ['', ' ', List.filled(4001, '字').join()]) {
      await expectLater(
        service.sendChat(5611, raw, scope: session.scope),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('频道历史合并去重、失败可重试、游标停滞保留已加载消息', () async {
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    adapter.respond = (_) => authReply({
      'messages': [_message(102), _message(103), _message(102)],
      'next_before': 102,
    });
    await controller.refresh();
    expect(controller.messages.map((m) => m.id), [102, 103]);
    adapter.respond = (_) => authReply({
      'error': {'code': 'forbidden'},
    }, 403);
    await controller.loadMore();
    expect(controller.error, isA<NodeLocApiException>());
    expect(controller.hasMore, isTrue);
    adapter.respond = (_) => authReply({
      'messages': [_message(101), _message(102)],
      'next_before': 101,
    });
    await controller.loadMore();
    expect(controller.error, isNull);
    expect(controller.messages.map((m) => m.id), [101, 102, 103]);
    await controller.loadMore();
    expect(controller.error, isA<FormatException>());
    expect(controller.messages.map((m) => m.id), [101, 102, 103]);
    adapter.respond = (_) => authReply({
      'messages': [_message(100)],
      'next_before': null,
    });
    await controller.loadMore();
    expect(controller.messages.map((m) => m.id), [100, 101, 102, 103]);
    expect(controller.hasMore, isFalse);
    final count = adapter.requests.length;
    await controller.loadMore();
    expect(adapter.requests.length, count);
    expect(
      adapter.requests.every((r) => r.uri.queryParameters['read'] == '0'),
      isTrue,
    );
  });

  test('staff_only 频道保留可读历史并由服务端校验发送权限', () async {
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '站务频道',
        joined: true,
        staffOnly: true,
      ),
    );
    addTearDown(controller.dispose);
    adapter.respond = (request) => request.method == 'GET'
        ? authReply({
            'messages': [_message(101)],
          })
        : authReply({
            'error': {'code': 'forbidden'},
          }, 403);

    await controller.refresh();

    expect(controller.loaded, isTrue);
    expect(controller.messages.single.id, 101);
    expect(controller.canCompose, isTrue);
    expect(await controller.send('由服务端校验权限'), isFalse);
    expect(controller.canCompose, isTrue);
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.method, 'POST');
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/chat/channels/5611/messages',
    );
  });

  test('未加入和成员字段缺失的频道均不能发送', () async {
    for (final joined in [false, null]) {
      final conversation = NodeLocChatConversation.fromJson({
        'id': 5611,
        'name': '频道',
        'joined': ?joined,
      }, kind: NodeLocChatKind.channel);
      final controller = NodeLocChatController(service, conversation);
      await controller.refresh();
      expect(await controller.send('正文'), isFalse);
      controller.dispose();
    }
    expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
  });

  test('群聊发送失败保留回复目标、连点去重、换号隔离迟到结果', () async {
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 61,
        kind: NodeLocChatKind.group,
        name: '群聊',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    controller.replyTo = 101;
    adapter.respond = (_) => authReply({
      'error': {'code': 'forbidden'},
    }, 403);
    expect(await controller.send('正文'), isFalse);
    expect(controller.replyTo, 101);
    final entered = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (_) {
      entered.complete();
      return response.future;
    };
    final pending = controller.send('正文');
    await entered.future;
    expect(await controller.send('正文'), isFalse);
    expect(jsonDecode(adapter.requests.last.data as String), {
      'raw': '正文',
      'reply_to': 101,
    });
    expect(adapter.requests.last.uri.path, '/api/v1/chat/channels/61/messages');
    session.setAccount(userId: 43, bearerToken: 'account-b');
    response.complete(authReply({'message': _message(102)}, 201));
    expect(await pending, isFalse);
    expect(controller.messages, isEmpty);
    expect(controller.replyTo, isNull);
    expect(controller.loaded, isFalse);
    expect(await controller.send('正文'), isFalse);
    expect(adapter.requests.length, 3);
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
    response.complete(
      authReply({
        'conversation_id': 17,
        'messages': [_message(101)],
      }),
    );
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
  test('已读提交使用 PUT 和准确消息标识，204 成功后才更新游标', () async {
    adapter.respond = (request) => request.method == 'PUT'
        ? authReply(null, 204)
        : authReply({
            'messages': [_message(110966), _message(110967)],
            'next_before': 110965,
          });
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.markReadUpTo(110967);
    expect(controller.confirmedReadId, 110967);
    final read = adapter.requests.singleWhere(
      (request) => request.method == 'PUT',
    );
    expect(read.uri.path, '/api/v1/chat/conversations/5611/read');
    expect(jsonDecode(read.data as String), {'message_id': 110967});
    await controller.markReadUpTo(110967);
    expect(
      adapter.requests.where((request) => request.method == 'PUT'),
      hasLength(1),
    );
  });

  test('历史分页始终 read=0 且不会产生已读提交', () async {
    var reads = 0;
    adapter.respond = (request) {
      if (request.method == 'GET') {
        reads++;
        return authReply({
          'messages': [_message(reads == 1 ? 110967 : 110966)],
          'next_before': reads == 1 ? 110966 : null,
        });
      }
      return authReply(null, 204);
    };
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.loadMore();
    expect(adapter.requests, hasLength(2));
    expect(
      adapter.requests.every((request) => request.method == 'GET'),
      isTrue,
    );
    expect(
      adapter.requests.every(
        (request) => request.uri.queryParameters['read'] == '0',
      ),
      isTrue,
    );
    expect(controller.confirmedReadId, isNull);
  });

  test('已读提交失败不推进游标，下一次可见回调可以重试', () async {
    var failed = true;
    adapter.respond = (request) {
      if (request.method == 'PUT' && failed) {
        failed = false;
        return authReply({
          'error': {'code': 'temporary_failure'},
        }, 500);
      }
      return request.method == 'PUT'
          ? authReply(null, 204)
          : authReply({
              'messages': [_message(110967)],
            });
    };
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.markReadUpTo(110967);
    expect(controller.confirmedReadId, isNull);
    expect(controller.readError, isA<NodeLocApiException>());
    await controller.markReadUpTo(110967);
    expect(controller.confirmedReadId, 110967);
    expect(
      adapter.requests.where((request) => request.method == 'PUT'),
      hasLength(2),
    );
  });

  test('账号切换会丢弃在途已读响应', () async {
    final entered = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.method == 'PUT') {
        entered.complete();
        return response.future;
      }
      return authReply({
        'messages': [_message(110967)],
      });
    };
    final controller = NodeLocChatController(
      service,
      const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final pending = controller.markReadUpTo(110967);
    await entered.future;
    session.setAccount(userId: 43, bearerToken: 'account-b');
    response.complete(authReply(null, 204));
    await pending;
    expect(controller.confirmedReadId, isNull);
    expect(controller.readError, isNull);
    expect(controller.messages, isEmpty);
  });
}

Map<String, Object?> _message(int id) => {
  'id': id,
  'from_me': true,
  'sender': 'sam',
  'html': '<p>hello</p>',
  'created_at': '2026-11-29T08:31:00Z',
};

Map<String, Object?> _node() => {
  'id': 17472,
  'slug': 'chit-chat',
  'name': '杂谈',
  'member': true,
  'level': 'quiet',
  'mode': 'on',
};

NodeLocChatConversation _nodeConversation() =>
    NodeLocChatConversation.fromJson(_node(), kind: NodeLocChatKind.node);
