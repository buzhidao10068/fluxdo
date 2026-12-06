import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:common_ui/common_ui.dart';
import 'package:fluxdo_render/fluxdo_render.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/main.dart';
import 'package:fluxdo/models/nodeloc_topic.dart';
import 'package:fluxdo/pages/nodeloc_directory_page.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/pages/nodeloc_topics_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/utils/platform_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TopicsAdapter implements HttpClientAdapter {
  _TopicsAdapter({this.response = '{"topics":[]}', this.respond, this.status});

  final String response;
  final String Function(RequestOptions)? respond;
  final int Function(RequestOptions)? status;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      respond?.call(options) ?? response,
      status?.call(options) ?? 200,
    );
  }

  @override
  void close({bool force = false}) => closed = true;
}

void main() {
  testWidgets('节点内搜索清除范围后选择标签，首页只刷新一次全站标签列表', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final adapter = _TopicsAdapter(
      respond: (options) => options.uri.path == '/api/v1/search'
          ? '{"tags":[{"name":"vps","label":"标签命中"}]}'
          : '{"topics":[]}',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicsPage(
              node: 'old-node',
              nodeName: '旧节点',
              tag: 'old-tag',
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                    apiBaseUrl: 'https://www.nodeloc.com/api/v1',
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'vps');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签命中'));
    await tester.pumpAndSettle();
    final requests = adapter.requests.where(
      (r) => r.uri.path == '/api/v1/topics',
    );
    expect(requests, hasLength(2));
    expect(requests.last.uri.queryParameters, {'tag': 'vps'});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final isPost in [false, true]) {
    testWidgets('首页搜索打开${isPost ? '帖子并定位楼层' : '主题'}只使用 NodeLoc 请求', (
      tester,
    ) async {
      PlatformUtils.debugDesktopOverride = false;
      addTearDown(() => PlatformUtils.debugDesktopOverride = null);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      LocaleSettings.setLocale(AppLocale.zh);
      final session = NodeLocSession(NodeLocSiteConfig.production);
      addTearDown(session.dispose);
      final adapter = _TopicsAdapter(
        respond: (options) {
          if (options.uri.path == '/api/v1/search') {
            return isPost
                ? '{"posts":[{"id":502,"topic_id":42,"post_number":2,"topic_title":"搜索命中"}]}'
                : '{"topics":[{"id":42,"title":"搜索命中"}]}';
          }
          if (options.uri.path == '/api/v1/topics/42') {
            return options.uri.queryParameters.containsKey('after')
                ? '{"topic":{"id":42,"title":"命中详情"},"posts":['
                      '{"id":502,"post_number":2,"html":"<p>搜索目标二楼</p>"}]}'
                : '{"topic":{"id":42,"title":"命中详情"},"posts":['
                      '{"id":501,"post_number":1,"html":"<p>${'首帖 ' * 2000}</p>"}],"next_after":1}';
          }
          return '{"topics":[]}';
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MainApp(
            createTransport: (language) => NodeLocApiTransport(
              acceptLanguage: language,
              session: session,
              adapter: adapter,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'VPS');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索命中'));
      await tester.pumpAndSettle();
      final page = tester.widget<NodeLocTopicDetailPage>(
        find.byType(NodeLocTopicDetailPage),
      );
      expect(page.topicId, 42);
      expect(page.initialPostNumber, isPost ? 2 : null);
      expect(find.text('命中详情'), findsOneWidget);
      if (isPost) {
        expect(adapter.requests.last.uri.queryParameters, {'after': '1'});
        expect(find.byKey(const ValueKey(502)).hitTestable(), findsOneWidget);
      }
      expect(
        adapter.requests.every(
          (request) => request.uri.path.startsWith('/api/v1/'),
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('首页主题卡按 ID 打开详情并只呈现响应中的首帖一次', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      respond: (options) => options.uri.path == '/api/v1/topics/42'
          ? '{"topic":{"id":42,"title":"详情主题"},"posts":['
                '{"id":501,"post_number":1,"author":"alice",'
                '"html":"<p>只有这一份首帖</p>"}],"next_after":1,'
                '"permissions":{"reply":false}}'
          : '{"topics":[{"id":42,"title":"列表主题"}]}',
    );
    NodeLocApiTransport createTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: adapter,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MainApp(createTransport: createTransport),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('列表主题', findRichText: true));
    await tester.pumpAndSettle();

    expect(find.byType(NodeLocTopicDetailPage), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/topics/42');
    expect(
      tester
          .widgetList<CachedParagraphText>(find.byType(CachedParagraphText))
          .where(
            (paragraph) => paragraph.result.span.toPlainText() == '只有这一份首帖',
          ),
      hasLength(1),
    );
    expect(find.text('详情主题'), findsOneWidget);
    expect(
      adapter.requests.every((request) => request.uri.path != '/t/42.json'),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('主题页浏览、搜索和选择单标签，分页保持筛选且清除后省略 tag', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      respond: (options) {
        if (options.uri.path == '/api/v1/tags') {
          return '{"tags":[{"name":"C++ / 中文&?","topic_count":2}]}';
        }
        if (!options.uri.queryParameters.containsKey('tag')) {
          return '{"topics":[]}';
        }
        return options.uri.queryParameters.containsKey('cursor')
            ? '{"topics":[{"id":2,"title":"标签下一页"}]}'
            : '{"topics":[{"id":1,"title":"标签首屏"}],"next_cursor":"tag +/="}';
      },
    );
    NodeLocApiTransport createTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: adapter,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MainApp(createTransport: createTransport),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('浏览标签'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/tags');
    await tester.enterText(find.byType(TextField), 'C++ / 中文&?');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, {'q': 'C++ / 中文&?'});
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    final topicRequests = adapter.requests.where(
      (request) =>
          request.uri.path == '/api/v1/topics' &&
          request.uri.queryParameters.containsKey('tag'),
    );
    expect(topicRequests.map((request) => request.uri.queryParameters), [
      {'tag': 'C++ / 中文&?'},
      {'tag': 'C++ / 中文&?', 'cursor': 'tag +/='},
    ]);
    expect(find.text('标签首屏', findRichText: true), findsOneWidget);
    expect(find.text('标签下一页', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('清除标签筛选'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, isEmpty);
    expect(find.byType(InputChip), findsNothing);
    expect(find.text('标签首屏', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('节点名按 slug 筛选，清除、目录切换与详情主题入口保持筛选', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      respond: (options) => switch (options.uri.path) {
        '/api/v1/nodes' =>
          '{"nodes":[{"id":15,"slug":"vps","name":"VPS"},'
              '{"id":99,"slug":"cloud","name":"云服务"}]}',
        '/api/v1/nodes/vps' => '{"node":{"id":15,"slug":"vps","name":"VPS"}}',
        _ =>
          options.uri.queryParameters.containsKey('node')
              ? '{"topics":[]}'
              : '{"topics":[{"id":1,"title":"待筛选主题",'
                    '"node_slug":"vps","node_name":"VPS"}]}',
      },
    );
    NodeLocApiTransport createTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: adapter,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MainApp(createTransport: createTransport),
      ),
    );
    await tester.pumpAndSettle();

    final nodeName = find.text('VPS', findRichText: true);
    await tester.tapAt(tester.getTopLeft(nodeName) + const Offset(4, 8));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, {'node': 'vps'});
    expect(find.text('待筛选主题', findRichText: true), findsNothing);
    expect(find.text('VPS'), findsOneWidget);

    await tester.tap(find.byTooltip('清除节点筛选'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, isEmpty);
    expect(find.text('待筛选主题', findRichText: true), findsOneWidget);

    for (final (name, slug) in [('云服务', 'cloud'), ('VPS', 'vps')]) {
      await tester.tap(find.byTooltip('搜索节点'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(adapter.requests.last.uri.queryParameters, {'node': slug});
      expect(find.byType(NodeLocDirectoryPage), findsNothing);
      expect(find.text(name), findsOneWidget);
    }

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, {'node': 'vps'});

    await tester.tap(find.byTooltip('搜索节点'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('节点详情').first);
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/nodes/vps');
    await tester.tap(find.byTooltip('查看节点主题'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/topics');
    expect(adapter.requests.last.uri.queryParameters, {'node': 'vps'});
    expect(
      adapter.requests.every(
        (request) => request.uri.origin == 'https://www.nodeloc.com',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('主题详情区分权限、资源与其他错误并按原 ID 重试', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    var status = 401;
    var code = 'unauthorized';
    final adapter = _TopicsAdapter(
      status: (_) => status,
      respond: (_) => status == 200
          ? '{"topic":{"id":42,"title":"恢复的主题"},"posts":[]}'
          : '{"error":{"code":"$code","message":"服务端限制原因"}}',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未登录或登录已过期'), findsOneWidget);
    expect(find.text('服务端限制原因'), findsOneWidget);
    for (final (nextStatus, nextCode, expected) in [
      (403, 'login_required', '未登录或登录已过期'),
      (403, 'trust_level_too_low', '信任等级不足，无法执行此操作'),
      (403, 'members_only', '需要成员权限才能执行此操作'),
      (403, 'topic_closed', '主题已关闭，回复受限'),
      (403, 'unknown_restriction', '没有权限执行此操作'),
      (404, 'not_found', '主题不存在'),
      (500, 'members_only', '主题加载失败'),
      (200, '', '恢复的主题'),
    ]) {
      status = nextStatus;
      code = nextCode;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
    }
    expect(adapter.requests, hasLength(9));
    expect(adapter.requests.map((request) => request.uri.path).toSet(), {
      '/api/v1/topics/42',
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('主题回复权限提示随响应更新，分页拒绝后撤下旧内容', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    var permissions = '';
    var closed = false;
    final adapter = _TopicsAdapter(
      status: (options) =>
          options.queryParameters.containsKey('after') ? 403 : 200,
      respond: (options) => options.queryParameters.containsKey('after')
          ? '{"error":{"code":"members_only","message":"当前会话受限"}}'
          : '{"topic":{"id":42,"title":"可读主题","closed":$closed},'
                '"posts":[],"next_after":1$permissions}',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('尚未确认回复权限，暂不可回复'), findsOneWidget);
    permissions = ',"permissions":{"reply":false,"moderate":true}';
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('当前账号无权回复此主题'), findsOneWidget);
    closed = true;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('主题已关闭，回复受限'), findsOneWidget);
    permissions = ',"permissions":{"reply":true}';
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('主题已关闭，回复受限'), findsNothing);
    expect(find.text('可读主题'), findsOneWidget);
    await tester.tap(find.text('加载更多楼层'));
    await tester.pumpAndSettle();
    expect(find.text('可读主题'), findsNothing);
    expect(find.text('需要成员权限才能执行此操作'), findsOneWidget);
    expect(find.text('当前会话受限'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('主题楼层跳转按 after 加载并定位楼层号', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    LocaleSettings.setLocale(AppLocale.zh);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      respond: (options) => options.uri.queryParameters.containsKey('after')
          ? '{"topic":{"id":42,"title":"可跳转主题"},"posts":['
                '{"id":502,"post_number":2,"html":"<p>目标二楼</p>"}],'
                '"next_after":null}'
          : '{"topic":{"id":42,"title":"可跳转主题"},"posts":['
                '{"id":501,"post_number":1,"html":"<p>${'首帖 ' * 2000}</p>"}],'
                '"next_after":1}',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('跳转到楼层'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2');
    await tester.pumpAndSettle();
    final confirmButton = find.ancestor(
      of: find.text('确定'),
      matching: find.byType(FilledButton),
    );
    expect(confirmButton, findsOneWidget);
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);
    await tester.tap(confirmButton);
    await tester.pumpAndSettle();
    expect(adapter.requests.map((request) => request.uri.queryParameters), [
      <String, dynamic>{},
      {'after': '1'},
    ]);
    expect(find.byKey(const ValueKey(502)).hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey(502))).dy,
      lessThan(500),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('合并主题打开目标并提示无法定位，普通 404 仍显示不存在', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      status: (options) => options.uri.path.endsWith('/42') ? 404 : 200,
      respond: (options) => options.uri.path.endsWith('/42')
          ? '{"error":{"code":"merged",'
                '"merged_into":{"topic_id":77,"post_number":6}}}'
          : '{"topic":{"id":77,"title":"合并目标"},"posts":['
                '{"id":770,"post_number":1,"html":"<p>目标首帖</p>"}],'
                '"next_after":null}',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('合并目标'), findsOneWidget);
    expect(find.text('已打开合并后的主题，但无法定位原楼层'), findsOneWidget);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/topics/42',
      '/api/v1/topics/77',
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final missingAdapter = _TopicsAdapter(
      status: (_) => 404,
      respond: (_) => '{"error":{"code":"not_found"}}',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicDetailPage(
              topicId: 42,
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: missingAdapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('主题不存在'), findsOneWidget);
    expect(find.text('合并目标'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('节点主题显示服务端拒绝与不存在结果，重试保留 slug 和排序', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({'nodeloc_topics_sort': 'fresh'});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    var status = 403;
    final adapter = _TopicsAdapter(
      status: (_) => status,
      respond: (_) => status == 200
          ? '{"topics":[]}'
          : '{"error":{"code":"node_unavailable","message":"节点暂不可用"}}',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicsPage(
              node: 'private-node',
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无权查看此节点'), findsOneWidget);
    expect(find.text('节点暂不可用'), findsOneWidget);
    status = 404;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('未找到此节点'), findsOneWidget);
    status = 200;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('节点暂不可用'), findsNothing);
    expect(adapter.requests, hasLength(3));
    expect(adapter.requests.map((request) => request.uri.path).toSet(), {
      '/api/v1/topics',
    });
    expect(
      adapter.requests.map((request) => request.uri.queryParameters),
      everyElement({'sort': 'fresh', 'node': 'private-node'}),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('首页排序菜单切换、分页、刷新和重新打开保留选择', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      respond: (options) {
        if (options.uri.queryParameters['sort'] != 'fresh') {
          return '{"topics":[{"id":1,"title":"最后活动主题"}]}';
        }
        if (options.uri.queryParameters.containsKey('cursor')) {
          return '{"topics":[{"id":2,"title":"最新创建主题"}]}';
        }
        return '{"topics":[],"next_cursor":"fresh+/=cursor"}';
      },
    );
    NodeLocApiTransport createTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: adapter,
    );
    Widget app() => ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MainApp(createTransport: createTransport),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(adapter.requests.single.uri.queryParameters, isEmpty);
    expect(find.text('最后活动主题', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('主题排序'));
    await tester.pumpAndSettle();
    expect(find.text('按最后活动'), findsOneWidget);
    await tester.tap(find.text('按创建时间最新'));
    await tester.pumpAndSettle();
    expect(find.text('最后活动主题', findRichText: true), findsNothing);
    expect(find.text('最新创建主题', findRichText: true), findsOneWidget);
    expect(prefs.getString('nodeloc_topics_sort'), 'fresh');
    expect(adapter.requests.map((request) => request.uri.queryParameters), [
      <String, String>{},
      {'sort': 'fresh'},
      {'sort': 'fresh', 'cursor': 'fresh+/=cursor'},
    ]);

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(adapter.requests[3].uri.queryParameters, {'sort': 'fresh'});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final requestsBeforeReopen = adapter.requests.length;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(adapter.requests[requestsBeforeReopen].uri.queryParameters, {
      'sort': 'fresh',
    });
    final menu = tester
        .widget<SwipeDismissiblePopupMenuButton<NodeLocTopicSort>>(
          find.byType(SwipeDismissiblePopupMenuButton<NodeLocTopicSort>),
        );
    expect(menu.initialValue, NodeLocTopicSort.fresh);

    await tester.tap(find.byTooltip('主题排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按最后活动'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, isEmpty);
    expect(prefs.getString('nodeloc_topics_sort'), 'activity');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('首页恢复 fresh 后语言和 transport 重建仍保留排序，节点页返回保持选择', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({'nodeloc_topics_sort': 'fresh'});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zh));
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final firstAdapter = _TopicsAdapter();
    final secondAdapter = _TopicsAdapter(
      respond: (options) {
        return options.uri.path.endsWith('/nodes')
            ? '{"nodes":[]}'
            : '{"topics":[]}';
      },
    );
    NodeLocApiTransport firstTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: firstAdapter,
    );
    NodeLocApiTransport secondTransport(String language) => NodeLocApiTransport(
      acceptLanguage: language,
      session: session,
      adapter: secondAdapter,
    );
    Widget app(NodeLocApiTransport Function(String) factory) => ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: TranslationProvider(
        child: Builder(
          builder: (context) => MaterialApp(
            locale: TranslationProvider.of(context).flutterLocale,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocTopicsPage(createTransport: factory),
          ),
        ),
      ),
    );

    await tester.pumpWidget(app(firstTransport));
    await tester.pumpAndSettle();
    expect(firstAdapter.requests.single.uri.queryParameters, {'sort': 'fresh'});
    await tester.pumpWidget(app(secondTransport));
    await tester.pumpAndSettle();
    expect(firstAdapter.closed, isTrue);
    expect(secondAdapter.requests.single.uri.queryParameters, {
      'sort': 'fresh',
    });

    await tester.tap(find.byTooltip('搜索节点'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocDirectoryPage), findsOneWidget);
    expect(secondAdapter.requests.last.uri.path, '/api/v1/nodes');
    Navigator.of(tester.element(find.byType(NodeLocDirectoryPage))).pop();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwipeDismissiblePopupMenuButton<NodeLocTopicSort>>(
            find.byType(SwipeDismissiblePopupMenuButton<NodeLocTopicSort>),
          )
          .initialValue,
      NodeLocTopicSort.fresh,
    );

    LocaleSettings.setLocale(AppLocale.en);
    await tester.pumpAndSettle();
    expect(secondAdapter.requests.last.uri.queryParameters, {'sort': 'fresh'});
    expect(secondAdapter.requests.last.headers['accept-language'], 'en');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('首页卡片显示作者、节点、统计和接口摘要，开启摘要补取也只请求话题列表', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({
      'pref_topic_card_style':
          '{"showExcerpt":true,"allowExcerptFetch":true,"showImages":true}',
    });
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter(
      response: '''{"topics":[{
        "id":120571,"title":"有一个 VPS 想出手了",
        "author":"Trevor_Philips","author_id":58315,
        "node_slug":"vps","node_name":"VPS",
        "reply_count":4,"views":96,"excerpt":"在 cloudcone 买的 VPS",
        "last_posted_at":"2026-12-03T19:51:16+08:00"
      }],"next_cursor":null}''',
    );
    var unexpectedClientCreations = 0;

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: MainApp(
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('有一个 VPS 想出手了', findRichText: true), findsOneWidget);
        expect(find.text('Trevor_Philips', findRichText: true), findsOneWidget);
        expect(find.text('VPS', findRichText: true), findsOneWidget);
        expect(find.text('在 cloudcone 买的 VPS'), findsOneWidget);
        expect(find.textContaining('4', findRichText: true), findsWidgets);
        expect(find.textContaining('96', findRichText: true), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      createHttpClient: (_) {
        unexpectedClientCreations++;
        throw StateError('话题列表以外不应创建 HTTP 客户端');
      },
    );

    expect(adapter.requests.single.uri.path, '/api/v1/topics');
    expect(unexpectedClientCreations, 0);
  });

  testWidgets('默认社区在启动、深链、后台恢复和退出时仅加载 NodeLoc 话题首页', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _TopicsAdapter();
    final binding = tester.binding;
    binding.platformDispatcher.defaultRouteNameTestValue =
        'https://linux.do/t/123';
    addTearDown(binding.platformDispatcher.clearDefaultRouteNameTestValue);
    var unexpectedClientCreations = 0;

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: MainApp(
              createTransport: (language) => NodeLocApiTransport(
                acceptLanguage: language,
                session: session,
                adapter: adapter,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NodeLocTopicsPage), findsOneWidget);

        for (final route in [
          'https://linux.do/t/123',
          'discourse://auth_redirect',
          'https://www.nodeloc.com/latest.json',
        ]) {
          expect(await binding.handlePushRoute(route), isTrue);
        }
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        expect(await binding.handleRequestAppExit(), AppExitResponse.exit);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      createHttpClient: (_) {
        unexpectedClientCreations++;
        throw StateError('话题列表以外不应创建 HTTP 客户端');
      },
    );

    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.origin, 'https://www.nodeloc.com');
    expect(request.uri.path, '/api/v1/topics');
    expect(request.headers, isNot(contains(HttpHeaders.cookieHeader)));
    expect(request.headers, isNot(contains(HttpHeaders.authorizationHeader)));
    expect(unexpectedClientCreations, 0);
    expect(adapter.closed, isTrue);
  });
}
