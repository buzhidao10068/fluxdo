import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_post_management_page.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _original = '查看原内容（仅版主和作者可见）';
const _html = '<p>删除前正文</p>';

Map<String, dynamic> _post({String? deletedBy = 'author'}) => {
  'id': 1108605,
  'post_number': 2,
  'author': 'target',
  'author_id': 75305,
  'kind': 'post',
  'html': _html,
  'deleted': true,
  'deleted_by': deletedBy,
  // 即使同时收到普通互动权限，删除态也不能创建这些入口。
  'can_edit': true,
  'can_delete': true,
  'can_report': true,
  'viewer_bookmarked': false,
  'upvotes': 0,
  'downvotes': 0,
  'viewer_vote': 0,
};

Iterable<String> _renderedHtml(WidgetTester tester) => tester
    .widgetList<NodeLocPostContent>(find.byType(NodeLocPostContent))
    .map((content) => content.html);

Future<void> _open(
  WidgetTester tester,
  NodeLocSession session,
  AuthAdapter adapter,
) async {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(session.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  LocaleSettings.setLocale(AppLocale.zh);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: TranslationProvider(
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocaleUtils.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: NodeLocTopicDetailPage(
            topicId: 122367,
            createTransport: (language) => NodeLocApiTransport(
              session: session,
              acceptLanguage: language,
              adapter: adapter,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AuthAdapter _detailAdapter(
  Map<String, dynamic> post, {
  bool moderate = false,
}) => AuthAdapter((request) {
  if (request.method == 'PUT') return ResponseBody.fromString('', 204);
  return authReply({
    'topic': {'id': 122367, 'can_accept': true},
    'permissions': {'reply': true, 'moderate': moderate},
    'posts': [post],
  });
});

void main() {
  for (final deletedBy in ['author', 'moderator', null]) {
    testWidgets('普通读者仅见删除占位：$deletedBy，即使接口返回正文和互动权限', (tester) async {
      final session = NodeLocSession(NodeLocSiteConfig.production)
        ..setAccount(userId: 58513, bearerToken: 'reader');
      final adapter = _detailAdapter(_post(deletedBy: deletedBy));
      await _open(tester, session, adapter);
      expect(
        find.text(switch (deletedBy) {
          'author' => '这条回复已被作者删除',
          'moderator' => '这条回复已被版主删除',
          _ => '已删除',
        }),
        findsOneWidget,
      );
      expect(_renderedHtml(tester), isEmpty);
      expect(find.text(_original), findsNothing);
      expect(find.text('恢复'), findsNothing);
      expect(find.text('原文与修订'), findsNothing);
      expect(find.byTooltip('收藏帖子'), findsNothing);
      expect(
        adapter.requests.every((r) => r.method == 'GET' || r.method == 'PUT'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('版主可展开作者删除的原文，换为普通读者后清除原文且没有恢复入口', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'moderator');
    final adapter = AuthAdapter((request) {
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      return authReply({
        'topic': {'id': 122367},
        'permissions': {'moderate': session.scope.userId == 58513},
        'posts': [_post()],
      });
    });
    await _open(tester, session, adapter);
    expect(_renderedHtml(tester), isEmpty);
    expect(find.text('恢复'), findsNothing);
    await tester.tap(find.text(_original));
    await tester.pumpAndSettle();
    expect(_renderedHtml(tester), [_html]);
    expect(find.byTooltip('收藏帖子'), findsNothing);
    session.setAccount(userId: 58514, bearerToken: 'reader');
    await tester.pumpAndSettle();
    expect(_renderedHtml(tester), isEmpty);
    expect(find.text(_original), findsNothing);
    expect(find.text('恢复'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('屏蔽作者的已删除帖子不能通过展开暴露原文', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'moderator');
    await _open(
      tester,
      session,
      _detailAdapter({..._post(), 'author_blocked': true}, moderate: true),
    );
    expect(find.text('这条回复已被作者删除'), findsOneWidget);
    expect(find.text('你屏蔽了这个人，点击展开'), findsNothing);
    expect(find.text(_original), findsNothing);
    expect(_renderedHtml(tester), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('版主恢复版主删除的回复经确认后重读正文与主题计数', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'moderator');
    var restored = false;
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/restore')) {
        expect(request.method, 'POST');
        restored = true;
        return ResponseBody.fromString('', 204);
      }
      if (request.uri.path.endsWith('/raw')) {
        return authReply({'error': 'forbidden'}, 403);
      }
      if (request.uri.path.endsWith('/revisions')) {
        return authReply({
          'post_id': 1108605,
          'can_restore': false,
          'revisions': [],
        });
      }
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      return authReply({
        'topic': {'id': 122367, 'reply_count': restored ? 6 : 5},
        'permissions': {'reply': true, 'moderate': true},
        'posts': [
          {
            ..._post(deletedBy: 'moderator'),
            'deleted': !restored,
            'html': restored ? _html : '',
          },
        ],
      });
    });
    await _open(tester, session, adapter);
    final controller = tester
        .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
        .map((builder) => builder.listenable)
        .whereType<NodeLocTopicDetailController>()
        .single;
    expect(controller.detail?.topic.replyCount, 5);
    expect(find.text('这条回复已被版主删除'), findsOneWidget);
    expect(find.text('恢复'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocPostManagementPage), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(restored, isFalse);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(restored, isTrue);
    expect(controller.detail?.topic.replyCount, 6);
    expect(find.text('这条回复已被版主删除'), findsNothing);
    expect(_renderedHtml(tester), [_html]);
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/restore')),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('作者恢复经二次确认，204 后重读主题和帖子并恢复正文互动', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 75305, bearerToken: 'author');
    var restored = false;
    var detailReadsAfterRestore = 0;
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/restore')) {
        expect(request.method, 'POST');
        restored = true;
        return ResponseBody.fromString('', 204);
      }
      if (request.uri.path.endsWith('/raw')) {
        return authReply({'error': 'forbidden'}, 403);
      }
      if (request.uri.path.endsWith('/revisions')) {
        return authReply({
          'post_id': 1108605,
          'can_restore': false,
          'revisions': [],
        });
      }
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      if (restored) detailReadsAfterRestore++;
      return authReply({
        'topic': {'id': 122367, 'reply_count': restored ? 1 : 0},
        'permissions': {'reply': true},
        'posts': [
          {..._post(), 'deleted': !restored, 'html': restored ? _html : ''},
        ],
      });
    });
    await _open(tester, session, adapter);
    final controller = tester
        .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
        .map((builder) => builder.listenable)
        .whereType<NodeLocTopicDetailController>()
        .single;
    expect(controller.detail?.topic.replyCount, 0);
    expect(find.text(_original), findsNothing);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocPostManagementPage), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(restored, isFalse);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(restored, isFalse);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(restored, isTrue);
    expect(detailReadsAfterRestore, 1);
    expect(controller.detail?.topic.replyCount, 1);
    expect(find.byType(NodeLocPostManagementPage), findsNothing);
    expect(find.text('这条回复已被作者删除'), findsNothing);
    expect(_renderedHtml(tester), [_html]);
    expect(find.byTooltip('收藏帖子'), findsOneWidget);
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/restore')),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });
}
