import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _expand = '你屏蔽了这个人，点击展开';

Map<String, dynamic> _post(
  int number, {
  bool? blocked,
  bool collapsed = false,
}) => {
  'id': 1108603 + number,
  'post_number': number,
  'author': 'target',
  'author_id': 75305,
  'kind': 'post',
  'html': '<p>正文 $number</p>',
  'viewer_bookmarked': false,
  'upvotes': 0,
  'downvotes': 0,
  'viewer_vote': 0,
  'author_blocked': ?blocked,
  'collapsed': collapsed,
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
  await tester.pumpWidget(
    TranslationProvider(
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
  );
  await tester.pumpAndSettle();
}

void main() {
  test('只有明确的 author_blocked 布尔真值触发折叠，复制和分页保留标记', () {
    for (final value in [null, false, 'true', 1]) {
      expect(
        NodeLocTopicPost.fromJson({
          ..._post(2, collapsed: true),
          'author_blocked': value,
        }).authorBlocked,
        isFalse,
      );
    }
    final post = NodeLocTopicPost.fromJson(_post(2, blocked: true));
    expect(post.authorBlocked, isTrue);
    final vote = (upvotes: 1, downvotes: 0, viewerVote: 1);
    final updated = post.withViewerState(bookmarked: true, vote: vote);
    expect(updated.authorBlocked, isTrue);
    expect(updated.viewerBookmarked, isTrue);
    expect(updated.vote, vote);
    final detail = NodeLocTopicDetail.fromJson({
      'topic': {'id': 122367},
      'posts': [_post(2, blocked: true)],
    });
    final merged = detail.append(
      detail,
      confirmedBookmarks: {post.id: true},
      confirmedVotes: {post.id: vote},
    );
    expect(merged.posts.single.authorBlocked, isTrue);
    expect(merged.posts.single.viewerBookmarked, isTrue);
    expect(merged.posts.single.vote, vote);
  });

  testWidgets('同一作者逐条展开，普通帖子及 collapsed 状态不触发屏蔽折叠', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'test-reader');
    var bookmarked = false;
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/bookmark')) {
        bookmarked = true;
        return ResponseBody.fromString('', 204);
      }
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      return authReply({
        'topic': {'id': 122367, 'closed': false},
        'permissions': {'reply': true, 'moderate': false},
        'posts': [
          _post(1),
          {..._post(2, blocked: true), 'viewer_bookmarked': bookmarked},
          _post(3, blocked: true),
          _post(4, blocked: false, collapsed: true),
        ],
      });
    });
    await _open(tester, session, adapter);
    expect(find.text(_expand), findsNWidgets(2));
    expect(_renderedHtml(tester), ['<p>正文 1</p>', '<p>正文 4</p>']);
    expect(find.byTooltip('收藏帖子'), findsNWidgets(2));
    expect(find.text('原文与修订'), findsNWidgets(2));
    await tester.tap(find.text(_expand).first);
    await tester.pumpAndSettle();
    expect(find.text(_expand), findsOneWidget);
    expect(_renderedHtml(tester), [
      '<p>正文 1</p>',
      '<p>正文 2</p>',
      '<p>正文 4</p>',
    ]);
    expect(find.text('原文与修订'), findsNWidgets(3));
    expect(find.byTooltip('收藏帖子'), findsNWidgets(3));
    await tester.tap(find.byTooltip('收藏帖子').at(1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    expect(find.text(_expand), findsOneWidget);
    expect(_renderedHtml(tester), [
      '<p>正文 1</p>',
      '<p>正文 2</p>',
      '<p>正文 4</p>',
    ]);
    expect(
      adapter.requests.where((r) => r.uri.path.contains('/users/')),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('刷新和账号切换重置展开状态，解除屏蔽后刷新恢复正文', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'account-a');
    var blocked = true;
    final adapter = AuthAdapter((request) {
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      return authReply({
        'topic': {'id': 122367},
        'posts': [_post(2, blocked: blocked ? true : null)],
      });
    });
    await _open(tester, session, adapter);
    for (final changeAccount in [false, true]) {
      expect(find.text(_expand), findsOneWidget);
      expect(_renderedHtml(tester), isEmpty);
      await tester.tap(find.text(_expand));
      await tester.pumpAndSettle();
      expect(_renderedHtml(tester), ['<p>正文 2</p>']);
      if (changeAccount) {
        session.setAccount(userId: 58514, bearerToken: 'account-b');
      } else {
        await tester.tap(find.byTooltip('刷新'));
      }
      await tester.pumpAndSettle();
    }
    expect(find.text(_expand), findsOneWidget);
    expect(_renderedHtml(tester), isEmpty);
    blocked = false;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text(_expand), findsNothing);
    expect(_renderedHtml(tester), ['<p>正文 2</p>']);
    expect(tester.takeException(), isNull);
  });
}
