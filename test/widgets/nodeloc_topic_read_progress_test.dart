import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_read_progress.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

ResponseBody _page(List<int> numbers, {int? after, int? resume, int id = 42}) =>
    authReply({
      'topic': {'id': id, 'last_read_post_number': resume},
      'posts': [
        for (final number in numbers)
          {
            'id': 900 + number,
            'post_number': number,
            'html': '<p>楼层$number</p>',
            'viewer_bookmarked': false,
          },
      ],
      'next_after': after,
    });

ResponseBody _success() => ResponseBody.fromString('', 204);

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocApiTransport transport;
  late NodeLocTopicDetailService service;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'reader');
    adapter = AuthAdapter((request) => _success());
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    service = NodeLocTopicDetailService(transport);
  });

  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  List<RequestOptions> writes() =>
      adapter.requests.where((request) => request.method == 'PUT').toList();

  Map<String, dynamic> payload(RequestOptions request) =>
      jsonDecode(request.data as String) as Map<String, dynamic>;

  Future<void> open(
    WidgetTester tester, {
    int? target,
    bool settle = true,
  }) async {
    LocaleSettings.setLocale(AppLocale.zh);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              initialPostNumber: target,
              createTransport: (_) => transport,
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  test('预取和收藏回读没有写入，匿名和过期会话不能提交进度', () async {
    adapter.respond = (_) => _page([1]);
    await service.detail(42);
    final old = session.scope;
    await service.readBookmark(
      topicId: 42,
      postId: 901,
      scope: old,
      cancelToken: CancelToken(),
    );
    session.setAnonymous();
    for (final scope in [old, session.scope]) {
      await expectLater(
        service.reportRead(
          topicId: 42,
          postNumber: 1,
          seconds: 1,
          end: true,
          scope: scope,
          cancelToken: CancelToken(),
        ),
        throwsA(isA<NodeLocStaleSessionException>()),
      );
    }
    expect(adapter.requests.map((request) => request.method), ['GET', 'GET']);
  });

  test('拒绝非 204 成功状态', () async {
    adapter.respond = (_) => authReply({});
    await expectLater(
      service.reportRead(
        topicId: 42,
        postNumber: 7,
        seconds: 3,
        end: false,
        scope: session.scope,
        cancelToken: CancelToken(),
      ),
      throwsA(isA<NodeLocProtocolException>()),
    );
  });

  test('未见有效楼层时不计时，关闭也不写入', () async {
    final progress = NodeLocTopicReadProgress(service, 42, session.scope);
    progress.observe(0, end: true);
    progress.tick(active: true);
    progress.flush();
    await progress.close();
    expect(writes(), isEmpty);
    await expectLater(
      service.reportRead(
        topicId: 42,
        postNumber: 0,
        seconds: 0,
        end: false,
        scope: session.scope,
        cancelToken: CancelToken(),
      ),
      throwsArgumentError,
    );
    expect(writes(), isEmpty);
  });

  testWidgets('匿名停留不记录，登录后零秒起表，立即退出也报告已见位置', (tester) async {
    session.setAnonymous();
    adapter.respond = (request) =>
        request.method == 'PUT' ? _success() : _page([7]);
    await open(tester);
    await tester.pump(const Duration(seconds: 20));
    expect(writes(), isEmpty);
    session.setAccount(userId: 2, bearerToken: 'another');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 30));
    expect(payload(writes().single), {
      'post_number': 7,
      'seconds': 0,
      'end': true,
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 30));
    expect(writes(), hasLength(1));
  });

  testWidgets('切换账号放弃未提交的秒数，按新账号的末楼恢复并节流', (tester) async {
    adapter.respond = (request) => request.method == 'PUT'
        ? _success()
        : _page(
            List.generate(30, (index) => index + 1),
            resume: session.scope.userId == 2 ? 30 : 1,
          );
    await open(tester);
    await tester.pump(const Duration(seconds: 2));
    session.setAccount(userId: 2, bearerToken: 'another');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(writes().map((request) => payload(request)['seconds']), [0, 0, 3]);
    expect(payload(writes().last), {
      'post_number': 30,
      'seconds': 3,
      'end': true,
    });
    await tester.pump(const Duration(seconds: 26));
    expect(writes(), hasLength(3));
    await tester.pump(const Duration(seconds: 1));
    expect(payload(writes().last)['seconds'], 27);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('恢复期间不记录预取楼层，到末尾后以真实楼层上报', (tester) async {
    final next = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.method == 'PUT') return _success();
      if (request.uri.queryParameters['after'] == '3') return next.future;
      return _page([1, 3], after: 3, resume: 37);
    };
    await open(tester, settle: false);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(seconds: 17));
    expect(writes(), isEmpty);
    expect(adapter.requests.last.uri.queryParameters['after'], '3');
    next.complete(_page(List.generate(31, (index) => index + 7)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(writes(), hasLength(2));
    final write = writes().last;
    expect(write.uri.path, '/api/v1/topics/42/read');
    expect(payload(write), {'post_number': 37, 'seconds': 3, 'end': true});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('显式首楼优先，分页未结束时在离开页面提交', (tester) async {
    adapter.respond = (request) => request.method == 'PUT'
        ? _success()
        : _page([1, 4], after: 4, resume: 7);
    await open(tester, target: 1);
    await tester.pump(const Duration(seconds: 2));
    expect(adapter.requests, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 30));
    expect(payload(writes().last), {
      'post_number': 4,
      'seconds': 2,
      'end': false,
    });
  });

  testWidgets('恢复短页无需滚动，仍从完成定位后开始计时', (tester) async {
    adapter.respond = (request) =>
        request.method == 'PUT' ? _success() : _page([1, 7], resume: 7);
    await open(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(writes().map((request) => payload(request)['seconds']), [0, 3]);
    expect(payload(writes().first)['post_number'], 7);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('合并目标的楼层优先，进度只写到新主题', (tester) async {
    adapter.respond = (request) {
      if (request.method == 'PUT') return _success();
      if (request.uri.path.endsWith('/42')) {
        return authReply({
          'error': {
            'code': 'merged',
            'merged_into': {'topic_id': 77, 'post_number': 30},
          },
        }, 404);
      }
      return _page(List.generate(30, (index) => index + 1), resume: 2, id: 77);
    };
    await open(tester, target: 1);
    await tester.pump(const Duration(seconds: 3));
    expect(writes(), hasLength(2));
    expect(writes().map((request) => request.uri.path).toSet(), {
      '/api/v1/topics/77/read',
    });
    expect(payload(writes().last)['post_number'], 30);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('楼层弹窗覆盖时提交并暂停阅读', (tester) async {
    adapter.respond = (request) =>
        request.method == 'PUT' ? _success() : _page([1]);
    await open(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('跳转到楼层'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 40));
    expect(writes(), hasLength(2));
    expect(payload(writes().last)['seconds'], 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('快速滚动不逐楼发送，后台暂停，返回后读到底部', (tester) async {
    adapter.respond = (request) => request.method == 'PUT'
        ? _success()
        : _page(List.generate(40, (index) => index + 1));
    await open(tester);
    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;
    for (var step = 1; step <= 10; step++) {
      position.jumpTo(step * 30);
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 2));
    expect(writes(), hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 30));
    expect(writes(), hasLength(2));
    expect(payload(writes().last)['post_number'], inInclusiveRange(2, 39));
    expect(payload(writes().last)['seconds'], 2);
    expect(payload(writes().last)['end'], false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(writes(), hasLength(3));
    expect(payload(writes().last)['seconds'], 1);
    expect(payload(writes().last)['post_number'], 40);
    expect(payload(writes().last)['end'], true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('空闲一分钟停止计时，重新操作后按增量上报', (tester) async {
    adapter.respond = (request) =>
        request.method == 'PUT' ? _success() : _page([1]);
    await open(tester);
    await tester.pump(const Duration(seconds: 90));
    expect(writes().map((request) => payload(request)['seconds']), [
      0,
      3,
      27,
      29,
    ]);
    await tester.tapAt(tester.getCenter(find.byType(Scrollable).first));
    await tester.pump(const Duration(seconds: 30));
    expect(payload(writes().last)['seconds'], 30);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 30));
    expect(writes(), hasLength(5));
  });

  testWidgets('短末页追加后重新检查底部', (tester) async {
    adapter.respond = (request) {
      if (request.method == 'PUT') return _success();
      if (request.uri.queryParameters['after'] == '1') return _page([5]);
      return _page([1], after: 1);
    };
    await open(tester);
    await tester.tap(find.byType(TextButton).last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 30));
    expect(payload(writes().last)['post_number'], 5);
    expect(payload(writes().last)['end'], true);
  });

  testWidgets('在途失败合并最新进度，离开后等待重试成功', (tester) async {
    final first = Completer<ResponseBody>();
    final progress = NodeLocTopicReadProgress(service, 42, session.scope);
    await tester.pump(const Duration(milliseconds: 30));
    adapter.respond = (_) => first.future;
    for (var number = 1; number <= 3; number++) {
      progress.observe(number, end: false);
      progress.tick(active: true);
    }
    await tester.pump(const Duration(milliseconds: 30));
    progress.observe(19, end: true);
    progress.tick(active: true);
    expect(writes(), hasLength(1));
    first.completeError(DioException(requestOptions: writes().last));
    await tester.pump(const Duration(milliseconds: 30));
    adapter.respond = (_) => _success();
    final done = progress.close();
    await tester.pump(const Duration(seconds: 2));
    await done;
    expect(writes(), hasLength(2));
    expect(payload(writes().last), {
      'post_number': 19,
      'seconds': 4,
      'end': true,
    });
  });

  testWidgets('限流期间不提前重发，换号后取消旧进度', (tester) async {
    adapter.respond = (_) => ResponseBody.fromString(
      '{}',
      429,
      headers: {
        'retry-after': ['12'],
      },
    );
    final progress = NodeLocTopicReadProgress(service, 42, session.scope);
    progress.observe(7, end: true);
    await tester.pump(const Duration(milliseconds: 30));
    final done = progress.close();
    await tester.pump(const Duration(seconds: 10));
    expect(writes(), hasLength(1));
    session.setAccount(userId: 2, bearerToken: 'another');
    await tester.pump(const Duration(seconds: 30));
    await done;
    expect(writes(), hasLength(1));
  });

  for (final status in [400, 401, 403, 404, 422]) {
    testWidgets('收到 $status 时停止心跳', (tester) async {
      adapter.respond = (_) => authReply({}, status);
      final progress = NodeLocTopicReadProgress(service, 42, session.scope);
      await tester.pump(const Duration(milliseconds: 30));
      progress.observe(9, end: true);
      progress.flush();
      await tester.pump(const Duration(seconds: 60));
      expect(writes(), hasLength(1));
      await progress.close();
    });
  }
}
