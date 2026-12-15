import 'dart:async';
import 'dart:convert';

import 'package:app_icons/app_icons.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _initial = {'upvotes': 4, 'downvotes': 0, 'viewer_vote': 0};
const _voted = {'upvotes': 5, 'downvotes': 0, 'viewer_vote': 1};

ResponseBody _detail({
  bool includePermissions = true,
  int? authorId,
  Map<String, int>? vote = _initial,
}) => authReply({
  'topic': {'id': 42, 'title': '投票测试'},
  if (includePermissions) 'permissions': {'reply': false, 'moderate': false},
  'posts': [
    {
      'id': 1107951,
      'author_id': ?authorId,
      'post_number': 1,
      'kind': 'post',
      'html': '<p>正文</p>',
      'viewer_bookmarked': false,
      ...?vote,
    },
  ],
});

Future<NodeLocSession> _open(WidgetTester tester, AuthAdapter adapter) async {
  final respond = adapter.respond;
  adapter.respond = (request) => request.uri.path.endsWith('/read')
      ? ResponseBody.fromString('', 204)
      : respond(request);
  final session = NodeLocSession(NodeLocSiteConfig.production)
    ..setAccount(userId: 1, bearerToken: 'test-token');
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
          topicId: 42,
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
  return session;
}

void main() {
  final icon = find.byIcon(AppIcons.thumbUp);
  final downIcon = find.byIcon(AppIcons.thumbDown);
  final disabled = find.byTooltip('暂不可投票');

  testWidgets('点赞在收藏左侧，等待确认后更新图标与计数，再点撤回', (tester) async {
    final pending = Completer<ResponseBody>();
    final adapter = AuthAdapter((request) {
      if (request.method == 'GET') return _detail();
      final body = jsonDecode(request.data as String);
      return body['value'] == 1 ? pending.future : authReply(_initial);
    });
    await _open(tester, adapter);
    expect(tester.widget<Icon>(icon).fill, 0);
    expect(tester.getCenter(icon).dx, lessThan(tester.getCenter(downIcon).dx));
    expect(
      tester.getCenter(downIcon).dx,
      lessThan(tester.getCenter(find.byTooltip('收藏帖子')).dx),
    );
    await tester.tap(find.byTooltip('赞同'));
    await tester.pump();
    expect(disabled, findsNWidgets(2));
    await tester.tap(downIcon);
    expect(find.text('4'), findsOneWidget);
    pending.complete(authReply(_voted));
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
    expect(tester.widget<Icon>(icon).fill, 1);
    await tester.tap(find.byTooltip('撤回赞同'));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(tester.widget<Icon>(icon).fill, 0);
    final votes = adapter.requests.where(
      (request) => request.uri.path == '/api/v1/posts/1107951/vote',
    );
    expect(votes.map((request) => jsonDecode(request.data as String)), [
      {'value': 1, 'from': 'topic'},
      {'value': 0, 'from': 'topic'},
    ]);
  });

  testWidgets('赞同直接改投反对，两个图标和票数同步更新，再点撤回反对', (tester) async {
    final adapter = AuthAdapter((request) {
      if (request.method == 'GET') return _detail(vote: _voted);
      final body = jsonDecode(request.data as String);
      return authReply(
        body['value'] == -1
            ? {'upvotes': 4, 'downvotes': 1, 'viewer_vote': -1}
            : _initial,
      );
    });
    await _open(tester, adapter);
    await tester.tap(find.byTooltip('反对'));
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(icon).fill, 0);
    expect(tester.widget<Icon>(downIcon).fill, 1);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byTooltip('撤回反对'));
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(downIcon).fill, 0);
    expect(find.text('0'), findsOneWidget);
    final votes = adapter.requests.where(
      (item) => item.uri.path.endsWith('/vote'),
    );
    expect(votes.map((item) => jsonDecode(item.data as String)), [
      {'value': -1, 'from': 'topic'},
      {'value': 0, 'from': 'topic'},
    ]);
  });

  testWidgets('本人帖子保留票数并禁用两种投票，不提交请求', (tester) async {
    final adapter = AuthAdapter((_) => _detail(authorId: 1));
    await _open(tester, adapter);
    expect(find.byTooltip('不能给自己的帖子投票'), findsNWidgets(2));
    expect(find.text('4'), findsOneWidget);
    await tester.tap(icon);
    await tester.tap(downIcon);
    await tester.pumpAndSettle();
    expect(
      adapter.requests.any((item) => item.uri.path.endsWith('/vote')),
      isFalse,
    );
  });

  testWidgets('权限缺失保留赞数但禁用，退出登录隐藏入口', (tester) async {
    final adapter = AuthAdapter((_) => _detail(includePermissions: false));
    final session = await _open(tester, adapter);
    expect(find.text('4'), findsOneWidget);
    await tester.tap(disabled.first);
    await tester.pumpAndSettle();
    expect(
      adapter.requests.any((item) => item.uri.path.endsWith('/vote')),
      isFalse,
    );
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(icon, findsNothing);
    expect(downIcon, findsNothing);
  });

  testWidgets('缺失投票状态隐藏入口，收藏不受影响', (tester) async {
    await _open(tester, AuthAdapter((_) => _detail(vote: null)));
    expect(icon, findsNothing);
    expect(downIcon, findsNothing);
    expect(find.byTooltip('收藏帖子'), findsOneWidget);
  });

  testWidgets('网页详情仅含回复和管理权限，普通帖显示赞数，加精记录隐藏入口', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({
        'topic': {'id': 42, 'vote_score': 138},
        'permissions': {'moderate': false, 'reply': true},
        'posts': [
          {
            'id': 1106094,
            'post_number': 1,
            'kind': 'post',
            'html': '<p>正文</p>',
            'can_edit': false,
            'can_delete': false,
            'upvotes': 138,
            'downvotes': 0,
            'viewer_vote': 0,
          },
          {
            'id': 1106104,
            'post_number': 3,
            'kind': 'action',
            'action_code': 'featured',
            'html': '',
            'upvotes': 0,
            'downvotes': 0,
            'viewer_vote': 0,
          },
        ],
      }),
    );
    await _open(tester, adapter);
    expect(find.text('138'), findsOneWidget);
    expect(find.byTooltip('赞同'), findsOneWidget);
    expect(find.byTooltip('反对'), findsOneWidget);
    expect(icon, findsOneWidget);
  });

  testWidgets('作者未知时收到 own_post，回读并显示服务端原因，禁用两个按钮', (tester) async {
    final adapter = AuthAdapter((request) {
      if (request.method == 'GET') return _detail();
      return authReply({
        'error': {'code': 'own_post', 'message': '不能给自己的帖子投票'},
      }, 403);
    });
    await _open(tester, adapter);
    await tester.tap(find.byTooltip('反对'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不能给自己的帖子投票'), findsOneWidget);
    expect(disabled, findsNWidgets(2));
    expect(find.text('4'), findsOneWidget);
    expect(
      adapter.requests.where((item) => item.method == 'GET'),
      hasLength(2),
    );
  });

  for (final seconds in [5, null]) {
    final wait = seconds ?? 30;
    testWidgets('限流等待 $wait 秒，到期仅恢复手动投票', (tester) async {
      var writes = 0;
      final adapter = AuthAdapter((request) {
        if (request.method == 'GET') return _detail();
        if (++writes > 1) return authReply(_voted);
        return ResponseBody.fromString(
          '{}',
          429,
          headers: {
            if (seconds != null) 'retry-after': [seconds.toString()],
          },
        );
      });
      await _open(tester, adapter);
      await tester.tap(find.byTooltip('赞同'));
      await tester.pumpAndSettle();
      expect(find.text('操作过于频繁，请等待 $wait 秒后重试'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(disabled, findsNWidgets(2));
      await tester.tap(downIcon);
      await tester.pump(Duration(seconds: wait - 1));
      expect(find.text('操作过于频繁，请等待 1 秒后重试'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('操作过于频繁'), findsNothing);
      expect(find.byTooltip('反对'), findsOneWidget);
      expect(writes, 1);
      await tester.tap(find.byTooltip('赞同'));
      await tester.pumpAndSettle();
      expect(writes, 2);
      expect(find.byTooltip('撤回赞同'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('投票结果不确定时保留票数，手动刷新只回读', (tester) async {
    var submitted = false;
    final adapter = AuthAdapter((request) {
      if (request.method == 'GET') {
        return _detail(vote: submitted ? _voted : _initial);
      }
      submitted = true;
      return authReply({}, 500);
    });
    await _open(tester, adapter);
    await tester.tap(find.byTooltip('赞同'));
    await tester.pumpAndSettle();
    expect(find.text('投票结果尚未确认，请刷新后再试'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await tester.tap(disabled.last);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('撤回赞同'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(
      adapter.requests.where((item) => item.uri.path.endsWith('/vote')),
      hasLength(1),
    );
  });
}
