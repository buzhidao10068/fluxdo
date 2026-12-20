import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_message.dart';
import 'package:fluxdo/pages/nodeloc_messages_page.dart';
import 'package:fluxdo/services/local_notification_service.dart'
    show navigatorKey;
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late Duration previousVisibilityInterval;
  setUpAll(() => LocaleSettings.setLocaleSync(AppLocale.zh));
  setUp(() {
    VisibilityDetectorController.instance.notifyNow();
    previousVisibilityInterval =
        VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'account-a');
    adapter = AuthAdapter((_) => authReply({'messages': []}));
  });
  tearDown(() {
    VisibilityDetectorController.instance.notifyNow();
    VisibilityDetectorController.instance.updateInterval =
        previousVisibilityInterval;
    session.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    String? username,
    NodeLocChatConversation? chat,
  }) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('zh'),
          supportedLocales: AppLocaleUtils.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: NodeLocMessagesPage(
            username: username,
            chat: chat,
            createTransport: (language) => NodeLocApiTransport(
              session: session,
              acceptLanguage: language,
              adapter: adapter,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('会话总览能打开用户名对应的空会话', (tester) async {
    adapter.respond = (request) => authReply(
      request.uri.path.endsWith('/chat')
          ? {
              'directs': [
                {'id': 17, 'with': 'alex'},
              ],
              'directs_next': null,
            }
          : {'messages': []},
    );
    await open(tester);
    expect(find.text('alex'), findsOneWidget);
    await tester.tap(find.text('alex'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/messages/alex');
    expect(adapter.requests.last.uri.queryParameters['read'], '0');
    expect(find.text(S.current.chat_noMessages), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('发送被封锁后保留草稿，成功重试后清空并显示消息', (tester) async {
    await open(tester, username: 'alex');
    final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
    await tester.enterText(draft, '测试私信');
    adapter.respond = (_) => authReply({
      'error': {'code': 'blocked'},
    }, 403);
    await tester.tap(find.text(S.current.chat_send));
    await tester.pumpAndSettle();
    expect(find.text(S.current.chat_nodeLocBlocked), findsOneWidget);
    expect(tester.widget<TextField>(draft).controller!.text, '测试私信');
    expect(adapter.requests.length, 2);
    adapter.respond = (_) => authReply({
      'message': {
        'id': 102,
        'from_me': true,
        'sender': 'sam',
        'html': '<p>测试私信</p>',
        'created_at': '2026-11-29T08:31:00Z',
      },
    }, 201);
    await tester.tap(find.text(S.current.chat_send));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(draft).controller!.text, isEmpty);
    expect(find.textContaining('sam'), findsOneWidget);
    expect(find.text(S.current.chat_nodeLocBlocked), findsNothing);
    expect(adapter.requests.length, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final kind in NodeLocChatKind.values) {
    testWidgets('${kind.name} 从总览打开、加载历史、回复失败保留草稿且成功后清空', (tester) async {
      final id = switch (kind) {
        NodeLocChatKind.channel => 5611,
        NodeLocChatKind.group => 61,
        NodeLocChatKind.node => 17472,
      };
      final name = '测试${kind.name}';
      Map<String, Object?> message(int messageId) => {
        'id': messageId,
        'from_me': false,
        'sender': 'alex',
        'html': '<p>消息 $messageId</p>',
        'created_at': '2026-12-19T08:30:00Z',
      };
      Finder content(int messageId) => find.byWidgetPredicate(
        (widget) =>
            widget is NodeLocPostContent &&
            widget.html == '<p>消息 $messageId</p>',
      );
      adapter.respond = (request) {
        if (request.uri.path.endsWith('/chat')) {
          return authReply({
            'directs': [],
            'channels': [
              if (kind == NodeLocChatKind.channel)
                {'id': id, 'name': name, 'joined': true},
            ],
            'groups': [
              if (kind == NodeLocChatKind.group) {'id': id, 'name': name},
            ],
            'nodes': [
              if (kind == NodeLocChatKind.node)
                {'id': id, 'name': name, 'slug': 'chit-chat', 'member': true},
            ],
          });
        }
        if (request.uri.path.endsWith('/chat/nodes/chit-chat')) {
          return authReply({
            'id': id,
            'name': name,
            'slug': 'chit-chat',
            'member': true,
          });
        }
        return authReply({
          'messages': [message(101)],
          'next_before': 101,
        });
      };
      await open(tester);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      final messageRequests = adapter.requests
          .where((request) => request.method == 'GET')
          .toList();
      expect(
        messageRequests.last.uri.path,
        '/api/v1/chat/channels/$id/messages',
      );
      expect(messageRequests.last.uri.queryParameters['read'], '0');
      expect(content(101), findsOneWidget);
      adapter.respond = (_) => authReply({
        'messages': [message(100)],
        'next_before': null,
      });
      await tester.tap(find.text(S.current.chat_nodeLocMore));
      await tester.pumpAndSettle();
      final historyRequest = adapter.requests.lastWhere(
        (request) =>
            request.method == 'GET' &&
            request.uri.queryParameters.containsKey('before'),
      );
      expect(historyRequest.uri.queryParameters['before'], '101');
      expect(historyRequest.uri.queryParameters['read'], '0');
      expect(content(100), findsOneWidget);
      expect(content(101), findsOneWidget);
      expect(find.text(S.current.chat_nodeLocMore), findsNothing);
      final target = find.byKey(const ValueKey(101));
      await tester.longPress(target);
      await tester.pumpAndSettle();
      expect(find.text(S.current.chat_replyingTo('alex')), findsOneWidget);
      await tester.tap(find.byTooltip(S.current.common_cancel));
      await tester.pumpAndSettle();
      expect(find.text(S.current.chat_replyingTo('alex')), findsNothing);
      await tester.longPress(target);
      await tester.pumpAndSettle();
      final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
      await tester.enterText(draft, '回复正文');
      adapter.respond = (_) => authReply({
        'error': {'code': 'forbidden'},
      }, kind == NodeLocChatKind.node ? 500 : 403);
      await tester.tap(find.text(S.current.chat_send));
      await tester.pumpAndSettle();
      expect(
        find.text(
          kind == NodeLocChatKind.node
              ? S.current.chat_nodeLocRequestFailed
              : S.current.network_forbidden,
        ),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(draft).controller!.text, '回复正文');
      expect(find.text(S.current.chat_replyingTo('alex')), findsOneWidget);
      adapter.respond = (_) => authReply({'message': message(102)}, 201);
      await tester.tap(find.text(S.current.chat_send));
      await tester.pumpAndSettle();
      final sendRequest = adapter.requests.lastWhere(
        (request) => request.method == 'POST',
      );
      expect(jsonDecode(sendRequest.data as String), {
        'raw': '回复正文',
        'reply_to': 101,
      });
      expect(tester.widget<TextField>(draft).controller!.text, isEmpty);
      expect(content(102), findsOneWidget);
      expect(find.text(S.current.chat_replyingTo('alex')), findsNothing);
      expect(find.text(S.current.network_forbidden), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('同名频道与节点群保留独立入口，节点详情未返回时禁发，404 后可重试', (tester) async {
    const node = NodeLocChatConversation(
      id: 17472,
      kind: NodeLocChatKind.node,
      name: '杂谈',
      slug: 'chit-chat',
      joined: true,
    );
    final pending = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.uri.path.endsWith('/chat')) {
        return authReply({
          'directs': [],
          'channels': [
            {'id': 5611, 'slug': 'chit-chat', 'name': '吹水群', 'joined': true},
          ],
          'nodes': [
            {
              'id': node.id,
              'slug': node.slug,
              'name': node.name,
              'member': true,
            },
          ],
        });
      }
      return pending.future;
    };
    await open(tester);
    expect(find.byKey(const ValueKey('chat-channel-5611')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-node-17472')), findsOneWidget);
    expect(find.text(S.current.chat_nodeLocNodeChat), findsOneWidget);
    await tester.tap(find.text('杂谈'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
    expect(tester.widget<TextField>(draft).enabled, isFalse);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, S.current.chat_send),
          )
          .onPressed,
      isNull,
    );
    expect(adapter.requests.length, 2);
    pending.complete(
      authReply({
        'error': {'code': 'not_found'},
      }, 404),
    );
    await tester.pumpAndSettle();
    expect(find.text(S.current.chat_nodeLocNotFound), findsOneWidget);
    expect(tester.widget<TextField>(draft).enabled, isFalse);
    adapter.respond = (request) => authReply(
      request.uri.path.contains('/chat/nodes/')
          ? {
              'id': node.id,
              'slug': node.slug,
              'name': node.name,
              'member': true,
            }
          : {'messages': []},
    );
    await tester.tap(find.text(S.current.common_retry));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(draft).enabled, isTrue);
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/chat/channels/17472/messages',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final restriction in [
    ('not_member', () => S.current.chat_nodeLocJoinRequired),
    ('read_only', () => S.current.chat_nodeLocReadOnly),
    ('muted', () => S.current.chat_nodeLocMuted),
    ('managers', () => S.current.chat_nodeLocManagersOnly),
    ('new_member', () => S.current.chat_nodeLocNewMember),
    ('unknown', () => S.current.chat_nodeLocRestricted),
  ]) {
    testWidgets('节点群 ${restriction.$1} 显示原因并禁用输入、发送与引用', (tester) async {
      adapter.respond = (request) => authReply(
        request.uri.path.contains('/chat/nodes/')
            ? {
                'id': 17472,
                'slug': 'chit-chat',
                'name': '杂谈',
                'member': true,
                'deny': restriction.$1,
              }
            : {
                'messages': [
                  {
                    'id': 101,
                    'from_me': false,
                    'sender': 'alex',
                    'html': '<p>消息</p>',
                    'created_at': '2026-12-19T08:30:00Z',
                  },
                ],
              },
      );
      await open(
        tester,
        chat: const NodeLocChatConversation(
          id: 17472,
          kind: NodeLocChatKind.node,
          name: '杂谈',
          slug: 'chit-chat',
          joined: true,
        ),
      );
      expect(find.text(restriction.$2()), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, S.current.chat_send),
            )
            .onPressed,
        isNull,
      );
      await tester.longPress(find.byKey(const ValueKey(101)));
      await tester.pumpAndSettle();
      expect(find.text(S.current.chat_replyingTo('alex')), findsNothing);
      expect(
        adapter.requests.where((request) => request.method == 'GET'),
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('未加入频道禁用输入、发送与回复', (tester) async {
    adapter.respond = (_) => authReply({
      'messages': [
        {
          'id': 101,
          'from_me': false,
          'sender': 'alex',
          'html': '<p>只读消息</p>',
          'created_at': '2026-12-19T08:30:00Z',
        },
      ],
    });
    await open(
      tester,
      chat: const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '只读频道',
      ),
    );
    expect(find.text(S.current.chat_nodeLocJoinRequired), findsOneWidget);
    final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
    expect(tester.widget<TextField>(draft).enabled, isFalse);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, S.current.chat_send),
          )
          .onPressed,
      isNull,
    );
    await tester.longPress(find.byKey(const ValueKey(101)));
    await tester.pumpAndSettle();
    expect(find.text(S.current.chat_replyingTo('alex')), findsNothing);
    expect(
      adapter.requests.where((request) => request.method == 'GET'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('staff_only 频道显示提示并由服务端校验发送权限', (tester) async {
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({
            'error': {'code': 'forbidden'},
          }, 403)
        : authReply({
            'messages': [
              {
                'id': 101,
                'from_me': false,
                'sender': 'alex',
                'html': '<p>站务消息</p>',
                'created_at': '2026-12-19T08:30:00Z',
              },
            ],
          });
    await open(
      tester,
      chat: const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '站务频道',
        joined: true,
        staffOnly: true,
      ),
    );

    expect(find.text(S.current.chat_nodeLocStaffOnly), findsOneWidget);
    final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
    expect(tester.widget<TextField>(draft).enabled, isTrue);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, S.current.chat_send),
          )
          .onPressed,
      isNotNull,
    );
    await tester.longPress(find.byKey(const ValueKey(101)));
    await tester.pumpAndSettle();
    expect(find.text(S.current.chat_replyingTo('alex')), findsOneWidget);
    await tester.enterText(draft, '发送由服务端验权');
    await tester.tap(find.text(S.current.chat_send));
    await tester.pumpAndSettle();
    expect(
      adapter.requests.lastWhere((request) => request.method == 'POST').method,
      'POST',
    );
    expect(find.text(S.current.network_forbidden), findsOneWidget);
    expect(tester.widget<TextField>(draft).controller!.text, '发送由服务端验权');
    expect(find.text(S.current.chat_replyingTo('alex')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('退出清除草稿并关闭发送，切换账号后旧页面保持失效', (tester) async {
    await open(tester, username: 'alex');
    final draft = find.byKey(const ValueKey('nodeloc-message-draft'));
    final input = tester.widget<TextField>(draft).controller!;
    await tester.enterText(draft, '旧账号的草稿');
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(input.text, isEmpty);
    expect(find.byKey(const ValueKey('nodeloc-message-draft')), findsNothing);
    expect(find.text(S.current.network_unauthorized), findsOneWidget);
    session.setAccount(userId: 43, bearerToken: 'account-b');
    await tester.pumpAndSettle();
    expect(find.text(S.current.network_unauthorized), findsOneWidget);
    expect(adapter.requests.length, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('可见消息提交准确标识，加载历史不回推已读位置', (tester) async {
    final previousInterval =
        VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    VisibilityDetectorController.instance.notifyNow();
    addTearDown(() {
      VisibilityDetectorController.instance.notifyNow();
      VisibilityDetectorController.instance.updateInterval = previousInterval;
    });
    var historyRequested = false;
    adapter.respond = (request) {
      if (request.method == 'PUT') return authReply(null, 204);
      if (request.uri.queryParameters.containsKey('before')) {
        historyRequested = true;
        return authReply({
          'messages': [
            {
              'id': 110966,
              'from_me': false,
              'sender': 'alex',
              'html': '<p>旧消息</p>',
              'created_at': '2026-12-19T08:29:00Z',
            },
          ],
          'next_before': null,
        });
      }
      return authReply({
        'messages': [
          {
            'id': 110967,
            'from_me': false,
            'sender': 'alex',
            'html': '<p>当前消息</p>',
            'created_at': '2026-12-19T08:30:00Z',
          },
        ],
        'next_before': 110966,
      });
    };
    await open(
      tester,
      chat: const NodeLocChatConversation(
        id: 5611,
        kind: NodeLocChatKind.channel,
        name: '频道',
        joined: true,
      ),
    );
    await tester.pumpAndSettle();
    final readRequests = adapter.requests
        .where((request) => request.method == 'PUT')
        .toList();
    expect(readRequests, hasLength(1));
    expect(
      readRequests.single.uri.path,
      '/api/v1/chat/conversations/5611/read',
    );
    expect(jsonDecode(readRequests.single.data as String), {
      'message_id': 110967,
    });

    await tester.tap(find.text(S.current.chat_nodeLocMore));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(historyRequested, isTrue);
    expect(
      adapter.requests.where((request) => request.method == 'PUT'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
