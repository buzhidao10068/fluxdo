import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_messages_page.dart';
import 'package:fluxdo/services/local_notification_service.dart'
    show navigatorKey;
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  setUpAll(() => LocaleSettings.setLocaleSync(AppLocale.zh));
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'account-a');
    adapter = AuthAdapter((_) => authReply({'messages': []}));
  });
  tearDown(() => session.dispose());

  Future<void> open(WidgetTester tester, {String? username}) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('zh'),
          supportedLocales: AppLocaleUtils.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: NodeLocMessagesPage(
            username: username,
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
}
