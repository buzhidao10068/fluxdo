import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_bookmarks_page.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _item = {
  'id': 55,
  'topic_id': 42,
  'post_id': 901,
  'post_number': 7,
  'topic_title': '收藏的主题',
  'author': 'tester',
};

ResponseBody _detail(bool saved) => authReply({
  'topic': {'id': 42, 'title': '只读主题', 'closed': true},
  'posts': [
    {
      'id': 901,
      'post_number': 7,
      'html': '<p>回复</p>',
      'viewer_bookmarked': saved,
    },
  ],
  'permissions': {'reply': false},
});

bool _isReading(RequestOptions request) =>
    request.method == 'PUT' && request.uri.path == '/api/v1/topics/42/read';

Future<NodeLocSession> _open(WidgetTester tester, AuthAdapter adapter) async {
  final respond = adapter.respond;
  adapter.respond = (request) =>
      _isReading(request) ? ResponseBody.fromString('', 204) : respond(request);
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
        home: NodeLocBookmarksPage(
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
  testWidgets('首屏重试、翻页重试、去重和退出清空', (tester) async {
    final adapter = AuthAdapter((_) => authReply({}, 500));
    final session = await _open(tester, adapter);
    adapter.respond = (_) => authReply({
      'bookmarks': [_item],
      'next_before': 35,
    });
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('tester · #7'), findsOneWidget);
    adapter.respond = (_) => authReply({}, 500);
    await tester.tap(find.text('加载更多收藏'));
    await tester.pumpAndSettle();
    adapter.respond = (_) => authReply({
      'bookmarks': [
        _item,
        {..._item, 'id': 2, 'topic_title': '后页'},
      ],
    });
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.text('收藏的主题'), findsOneWidget);
    expect(find.text('后页'), findsOneWidget);
    expect(find.text('加载更多收藏'), findsNothing);
    session.setAnonymous();
    await tester.pump();
    expect(find.text('后页'), findsNothing);
    expect(find.text('未登录或登录已过期'), findsOneWidget);
  });

  testWidgets('定位收藏楼层，关闭主题也能取消，回读重试不重复写，返回刷新', (tester) async {
    var saved = true;
    var failRead = false;
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/bookmarks')) {
        return authReply({
          'bookmarks': [if (saved) _item],
        });
      }
      if (request.method == 'DELETE') {
        saved = false;
        failRead = true;
        return ResponseBody.fromString('', 204);
      }
      return failRead ? authReply({}, 500) : _detail(saved);
    });
    await _open(tester, adapter);
    await tester.tap(find.text('收藏的主题'));
    await tester.pumpAndSettle();
    final detail = tester.widget<NodeLocTopicDetailPage>(
      find.byType(NodeLocTopicDetailPage),
    );
    expect(detail.topicId, 42);
    expect(detail.initialPostNumber, 7);
    await tester.tap(find.byTooltip('取消收藏'));
    await tester.pumpAndSettle();
    expect(find.text('无法确认收藏状态，请重试'), findsOneWidget);
    failRead = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('收藏帖子'), findsOneWidget);
    expect(
      adapter.requests
          .where((request) => !_isReading(request))
          .where((request) => request.method != 'GET')
          .single
          .uri
          .path,
      '/api/v1/posts/901/bookmark',
    );
    Navigator.of(tester.element(find.byType(NodeLocTopicDetailPage))).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 30));
    final reading = adapter.requests.where(_isReading).single;
    expect(jsonDecode(reading.data as String), {
      'post_number': 7,
      'seconds': 0,
      'end': true,
    });
    expect(find.text('暂无收藏'), findsOneWidget);
    expect(find.text('收藏的主题'), findsNothing);
  });

  for (final leave in [true, false]) {
    testWidgets('取消收藏后立即${leave ? '返回列表' : '刷新详情'}，写入完成后展示最新状态', (
      tester,
    ) async {
      var saved = true;
      final write = Completer<ResponseBody>();
      final adapter = AuthAdapter((request) {
        if (request.method == 'DELETE') return write.future;
        if (request.uri.path.endsWith('/bookmarks')) {
          return authReply({
            'bookmarks': [if (saved) _item],
          });
        }
        return _detail(saved);
      });
      await _open(tester, adapter);
      await tester.tap(find.text('收藏的主题'));
      await tester.pumpAndSettle();
      final detail = tester.element(find.byType(NodeLocTopicDetailPage));
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 30));
      final requests = adapter.requests.where(
        (request) => !_isReading(request),
      );
      expect(requests.last.method, 'DELETE');
      if (leave) {
        Navigator.of(detail).pop();
      } else {
        await tester.tap(find.byTooltip(detail.l10n.common_refresh));
      }
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      if (leave) expect(detail.mounted, isFalse);
      expect(requests.last.method, 'DELETE');
      saved = false;
      write.complete(ResponseBody.fromString('', 204));
      await tester.pumpAndSettle();
      expect(
        leave ? find.text('暂无收藏') : find.byTooltip('收藏帖子'),
        findsOneWidget,
      );
      expect(requests.map((request) => request.method), [
        'GET',
        'GET',
        'DELETE',
        'GET',
      ]);
    });
  }

  testWidgets('详情退出后隐藏收藏操作', (tester) async {
    final adapter = AuthAdapter(
      (request) => request.uri.path.endsWith('/bookmarks')
          ? authReply({
              'bookmarks': [_item],
            })
          : _detail(false),
    );
    final session = await _open(tester, adapter);
    await tester.tap(find.text('收藏的主题'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('收藏帖子'), findsOneWidget);
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(find.byTooltip('收藏帖子'), findsNothing);
    expect(find.byTooltip('取消收藏'), findsNothing);
  });
}
