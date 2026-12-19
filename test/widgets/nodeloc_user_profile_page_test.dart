import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_display_title.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/pages/nodeloc_user_profile_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_user_title.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter({this.includeAchievements = false});

  final bool includeAchievements;
  final requests = <RequestOptions>[];
  final responses = <ResponseBody>[];
  final achievementResponses = <ResponseBody>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    if (options.uri.pathSegments.contains('achievements')) {
      if (!includeAchievements) return _json({'showcase': []});
      requests.add(options);
      return achievementResponses.removeAt(0);
    }
    requests.add(options);
    return responses.removeAt(0);
  }

  @override
  void close({bool force = false}) {}

  NodeLocApiTransport transport(String language) => NodeLocApiTransport(
    acceptLanguage: language,
    apiBaseUrl: 'https://www.nodeloc.com/api/v1',
    adapter: this,
  );
}

ResponseBody _json(Object value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status);

Map<String, Object?> _profile({Map<String, Object?> user = const {}}) => {
  'user': {'id': 7, 'username': 'reader', ...user},
};

Future<void> _open(WidgetTester tester, Widget home) async {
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
          home: home,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final compact in [false, true]) {
    testWidgets('资料页与卡片屏蔽、解除后回读：$compact', (tester) async {
      final session = NodeLocSession(NodeLocSiteConfig.production)
        ..setAccount(userId: 1, bearerToken: 'account-a');
      addTearDown(session.dispose);
      final adapter = _Adapter()
        ..responses.addAll([
          _json(_profile(user: {'viewer_blocked': false})),
          ResponseBody.fromString('', 204),
          _json(_profile(user: {'viewer_blocked': true})),
          ResponseBody.fromString('', 204),
          _json(_profile(user: {'viewer_blocked': false})),
          _json(_profile(user: {'viewer_blocked': false})),
          _json(_profile(user: {'viewer_blocked': false})),
        ]);
      NodeLocApiTransport transport(String language) => NodeLocApiTransport(
        acceptLanguage: language,
        session: session,
        adapter: adapter,
      );
      await _open(
        tester,
        compact
            ? Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showNodeLocUserCard(
                      context,
                      username: 'reader',
                      createTransport: transport,
                    ),
                    child: const Text('打开卡片'),
                  ),
                ),
              )
            : NodeLocUserProfilePage(
                username: 'reader',
                createTransport: transport,
              ),
      );
      if (compact) {
        await tester.tap(find.text('打开卡片'));
        await tester.pumpAndSettle();
      }
      final block = find.byKey(const ValueKey('nodeloc-user-block'));
      expect(find.text('屏蔽用户'), findsOneWidget);
      // viewer_following 缺失不影响独立的屏蔽入口。
      expect(find.byKey(const ValueKey('nodeloc-user-follow')), findsNothing);
      await tester.tap(block);
      await tester.pumpAndSettle();
      expect(find.text('解除屏蔽'), findsOneWidget);
      await tester.tap(block);
      await tester.pumpAndSettle();
      expect(find.text('屏蔽用户'), findsOneWidget);
      expect(adapter.requests.map((r) => r.method), [
        'GET',
        'PUT',
        'GET',
        'DELETE',
        'GET',
      ]);
      session.setAnonymous();
      await tester.pumpAndSettle();
      expect(block, findsNothing);
      session.setAccount(userId: 7, bearerToken: 'account-b');
      await tester.pumpAndSettle();
      expect(block, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('屏蔽拒绝展示服务端原因，状态不伪装成成功', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'account-a');
    addTearDown(session.dispose);
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_profile(user: {'viewer_blocked': false})),
        _json({
          'error': {'code': 'rejected', 'message': '不能屏蔽自己'},
        }, status: 422),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: (language) => NodeLocApiTransport(
          acceptLanguage: language,
          session: session,
          adapter: adapter,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('nodeloc-user-block')));
    await tester.pumpAndSettle();
    expect(find.text('不能屏蔽自己'), findsOneWidget);
    expect(find.text('屏蔽用户'), findsOneWidget);
    expect(find.text('解除屏蔽'), findsNothing);
  });

  testWidgets('粉丝与关注入口按需加载，列表用户可进入资料', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_profile(user: {'follower_count': 1, 'following_count': 0})),
        _json({
          'users': [
            {'username': 'fan', 'since': '2026-12-14T09:01:50.975537+08:00'},
          ],
        }),
        _json(_profile(user: {'username': 'fan'})),
        _json({'users': []}),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('粉丝'));
    await tester.pumpAndSettle();
    expect(find.text('fan'), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/users/reader/followers');
    await tester.tap(find.text('fan'));
    await tester.pumpAndSettle();
    expect(find.text('@fan'), findsOneWidget);
    Navigator.of(tester.element(find.text('@fan'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关注').last);
    await tester.pumpAndSettle();
    final l10n = tester.element(find.byType(NodeLocUserProfilePage)).l10n;
    expect(find.text(l10n.common_noContent), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/users/reader/following');
    expect(tester.takeException(), isNull);
  });

  testWidgets('粉丝列表访问被拒绝时显示权限错误，可刷新重试', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_profile(user: {'follower_count': 1})),
        _json({
          'error': {'code': 'forbidden', 'message': '拒绝访问'},
        }, status: 403),
        _json({'users': []}),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    await tester.tap(find.text('粉丝'));
    await tester.pumpAndSettle();
    final l10n = tester.element(find.byType(NodeLocUserProfilePage)).l10n;
    expect(find.text(l10n.network_forbidden), findsOneWidget);
    expect(find.text(l10n.common_noContent), findsNothing);
    await tester.tap(find.text(l10n.common_retry));
    await tester.pumpAndSettle();
    expect(find.text(l10n.network_forbidden), findsNothing);
    expect(find.text(l10n.common_noContent), findsOneWidget);
  });

  testWidgets('已登录他人资料关注并回读，匿名和本人隐藏操作', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'fixture-token');
    addTearDown(session.dispose);
    final adapter = _Adapter()
      ..responses.addAll([
        _json(
          _profile(user: {'viewer_following': false, 'viewer_blocked': true}),
        ),
        ResponseBody.fromString('', 204),
        _json(
          _profile(user: {'viewer_following': true, 'viewer_blocked': true}),
        ),
        _json(_profile(user: {'viewer_following': true})),
        _json(_profile(user: {'viewer_following': true})),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: (language) => NodeLocApiTransport(
          acceptLanguage: language,
          session: session,
          adapter: adapter,
        ),
      ),
    );
    final follow = find.byKey(const ValueKey('nodeloc-user-follow'));
    expect(follow, findsOneWidget);
    await tester.tap(follow);
    await tester.pumpAndSettle();
    expect(find.text('已关注'), findsOneWidget);
    expect(adapter.requests.map((r) => r.method), ['GET', 'PUT', 'GET']);
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(follow, findsNothing);
    session.setAccount(userId: 7, bearerToken: 'own-token');
    await tester.pumpAndSettle();
    expect(follow, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('记录栏目按需请求并保留缓存，评论使用主题和楼层导航', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_profile()),
        _json({
          'posts': [
            {
              'id': 1103322,
              'topic_id': 120850,
              'post_number': 4,
              'topic_title': '帖子 HTML 渲染测试',
              'excerpt': '测试',
            },
          ],
          'next_cursor': null,
        }),
        _json({'topics': [], 'next_cursor': null}),
        _json({
          'topic': {'id': 120850, 'title': '目标主题'},
          'posts': [],
        }),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    expect(adapter.requests, hasLength(1));
    Future<void> select(String label) async {
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await select('回复记录');
    expect(find.text('帖子 HTML 渲染测试'), findsOneWidget);
    await select('主题记录');
    expect(find.text('帖子 HTML 渲染测试'), findsNothing);
    await select('回复记录');
    expect(adapter.requests, hasLength(3));
    await tester.tap(find.text('帖子 HTML 渲染测试'));
    await tester.pumpAndSettle();
    final page = tester.widget<NodeLocTopicDetailPage>(
      find.byType(NodeLocTopicDetailPage),
    );
    expect(page.topicId, 120850);
    expect(page.initialPostNumber, 4);
    expect(adapter.requests.last.uri.path, '/api/v1/topics/120850');
    expect(tester.takeException(), isNull);
  });

  testWidgets('投票普通空结果与隐私隐藏分别显示', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_profile()),
        _json({'items': [], 'next_offset': null, 'private': false}),
        _json({'items': [], 'next_offset': null, 'private': true}),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('投票记录').last);
    await tester.pumpAndSettle();
    final l10n = tester.element(find.byType(NodeLocUserProfilePage)).l10n;
    expect(find.text(l10n.common_noContent), findsOneWidget);
    expect(find.text('此用户的动态不可见'), findsNothing);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('此用户的动态不可见'), findsOneWidget);
    expect(find.text(l10n.common_noContent), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缺失头衔、统计及隐私字段时仍显示资料，不补零', (tester) async {
    final adapter = _Adapter()..responses.add(_json(_profile()));
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    expect(find.text('@reader'), findsOneWidget);
    expect(find.text('收到的赞成票'), findsNothing);
    expect(find.text('访问天数'), findsNothing);
    expect(find.text('0'), findsNothing);
    expect(find.byType(Chip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('刷新为隐私响应后清除段位和声望，显式零值仍显示', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json({
          ..._profile(user: {'trust_level': 4, 'tier_name': '钻石'}),
          'stats': {'votes_received': 448},
        }),
        _json({
          ..._profile(),
          'stats': {'post_count': 0},
        }),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    expect(find.textContaining('钻石'), findsOneWidget);
    expect(find.text('收到的赞成票'), findsOneWidget);
    expect(find.text('448'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.byType(Chip), findsNothing);
    expect(find.text('收到的赞成票'), findsNothing);
    expect(find.text('448'), findsNothing);
    expect(find.text('帖子'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未知用户呈现 404 状态并可重试', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json({
          'error': {'code': 'not_found', 'message': '用户不存在'},
        }, status: 404),
        _json(_profile()),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );
    expect(find.text('用户不存在'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('@reader'), findsOneWidget);
    expect(find.text('用户不存在'), findsNothing);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/users/reader',
      '/api/v1/users/reader',
    ]);
  });

  testWidgets('帖子作者打开卡片再进入完整资料，返回保留主题', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json({
          'topic': {'id': 42, 'title': '主题保留'},
          'posts': [
            {
              'id': 1,
              'post_number': 1,
              'html': '<p>正文</p>',
              'author': 'reader',
              'author_title': '作者头衔',
              'author_title_style': {'color': '#e4c862', 'effect': 'rainbow'},
            },
          ],
        }),
        _json(_profile(user: {'title': '资料头衔'})),
        _json(_profile(user: {'title': '资料头衔'})),
      ]);
    await _open(
      tester,
      NodeLocTopicDetailPage(topicId: 42, createTransport: adapter.transport),
    );
    expect(find.text('作者头衔'), findsOneWidget);
    await tester.tap(find.text('reader'));
    await tester.pumpAndSettle();
    expect(find.text('查看资料'), findsOneWidget);
    expect(find.text('资料头衔'), findsOneWidget);
    await tester.tap(find.text('查看资料'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocUserProfilePage), findsOneWidget);
    expect(find.text('查看资料'), findsNothing);
    expect(find.text('@reader'), findsOneWidget);
    Navigator.of(tester.element(find.text('@reader'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('主题保留'), findsOneWidget);
    expect(find.text('作者头衔'), findsOneWidget);
    expect(find.text('查看资料'), findsNothing);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/topics/42',
      '/api/v1/users/reader',
      '/api/v1/users/reader',
    ]);
    expect(tester.takeException(), isNull);
  });

  for (final (source, hasTier, expected) in [
    ('tier', true, 1),
    ('tier', false, 1),
    ('achievement', true, 2),
  ]) {
    testWidgets('头衔来源 $source，独立段位 $hasTier，按来源去重', (tester) async {
      final adapter = _Adapter()
        ..responses.add(
          _json(
            _profile(
              user: {
                'title': '钻石',
                'title_source': source,
                if (hasTier) 'tier_name': '钻石',
              },
            ),
          ),
        );
      await _open(
        tester,
        NodeLocUserProfilePage(
          username: 'reader',
          createTransport: adapter.transport,
        ),
      );
      expect(find.text('钻石'), findsNWidgets(expected));
    });
  }

  testWidgets('本人可固定已解锁成就，展示状态以 showcase key 为准', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'account-a');
    addTearDown(session.dispose);
    final adapter = _Adapter(includeAchievements: true)
      ..responses.add(_json(_profile()))
      ..achievementResponses.addAll([
        _json({
          'max_showcase': 3,
          'showcase': ['early'],
          'achievements': [
            {
              'key': 'early',
              'name': '最初的结',
              'tier_name': '稀有级',
              'unlocked': true,
              // 本人接口中 pinned 与 showcase 偶尔不一致，以 showcase 为准。
              'pinned': false,
            },
            {
              'key': 'weekly-helper',
              'name': '雪中送炭',
              'tier_name': '银级',
              'unlocked': true,
              'pinned': false,
            },
            {
              'key': 'votes_10k',
              'name': '万人赞同',
              'tier_name': '金级',
              'unlocked': false,
              'pinned': false,
            },
          ],
        }),
        ResponseBody.fromString('', 204),
        _json({
          'max_showcase': 3,
          'showcase': ['early', 'weekly-helper'],
          'achievements': [
            {'key': 'early', 'name': '最初的结', 'unlocked': true, 'pinned': false},
            {
              'key': 'weekly-helper',
              'name': '雪中送炭',
              'unlocked': true,
              'pinned': false,
            },
          ],
        }),
        ResponseBody.fromString('', 204),
        _json({
          'max_showcase': 3,
          'showcase': [],
          'achievements': [
            {'key': 'early', 'name': '最初的结', 'unlocked': true, 'pinned': true},
            {
              'key': 'weekly-helper',
              'name': '雪中送炭',
              'unlocked': true,
              'pinned': true,
            },
          ],
        }),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: (language) => NodeLocApiTransport(
          acceptLanguage: language,
          session: session,
          adapter: adapter,
        ),
      ),
    );

    expect(find.text('最初的结'), findsOneWidget);
    expect(find.text('雪中送炭'), findsOneWidget);
    expect(find.text('万人赞同'), findsOneWidget);
    final l10n = tester.element(find.byType(NodeLocUserProfilePage)).l10n;
    await tester.tap(find.byTooltip(l10n.user_nodeLocAchievementPin));
    await tester.pumpAndSettle();
    expect(adapter.requests.map((request) => request.method), [
      'GET',
      'GET',
      'PUT',
      'GET',
    ]);
    expect(
      adapter.requests[2].uri.path,
      '/api/v1/achievements/weekly-helper/pin',
    );

    await tester.tap(find.byTooltip(l10n.user_nodeLocAchievementUnpin).first);
    await tester.pumpAndSettle();
    expect(adapter.requests.map((request) => request.method), [
      'GET',
      'GET',
      'PUT',
      'GET',
      'DELETE',
      'GET',
    ]);
    expect(adapter.requests[4].uri.path, '/api/v1/achievements/early/pin');
    expect(tester.takeException(), isNull);
  });

  testWidgets('他人主页只展示 showcase 中固定的成就', (tester) async {
    final adapter = _Adapter(includeAchievements: true)
      ..responses.add(_json(_profile()))
      ..achievementResponses.addAll([
        _json({
          'reputation': 18801,
          'showcase': [
            {'key': 'early', 'name': '最初的结', 'tier_name': '稀有级'},
            {'key': 'votes_10k', 'name': '万人赞同', 'tier_name': '金级'},
          ],
        }),
      ]);
    await _open(
      tester,
      NodeLocUserProfilePage(
        username: 'reader',
        createTransport: adapter.transport,
      ),
    );

    expect(find.text('最初的结'), findsOneWidget);
    expect(find.text('万人赞同'), findsOneWidget);
    expect(find.byTooltip('固定到个人展示'), findsNothing);
    expect(find.text('暂无可展示的成就'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('头衔 $brightness 主题、放大字体和减少动效下静态可读', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: const MediaQueryData(
              disableAnimations: true,
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: Column(
                children: [
                  NodeLocUserTitle(
                    title: NodeLocDisplayTitle(
                      text: '只有背景',
                      style: NodeLocTitleStyle.fromJson({'bg': '#000000'}),
                    ),
                  ),
                  NodeLocUserTitle(
                    title: NodeLocDisplayTitle(
                      text: '未知特效',
                      style: NodeLocTitleStyle.fromJson({
                        'color': 'invalid',
                        'bg': '#fff',
                        'effect': 'future',
                      }),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('只有背景'), findsOneWidget);
      expect(find.text('未知特效'), findsOneWidget);
      final text = tester.widget<Text>(find.text('只有背景'));
      final container = tester.widget<Container>(
        find
            .ancestor(of: find.text('只有背景'), matching: find.byType(Container))
            .first,
      );
      final fill = (container.decoration as BoxDecoration).color!;
      final luminance = [
        text.style!.color!.computeLuminance(),
        fill.computeLuminance(),
      ]..sort();
      expect(
        (luminance.last + 0.05) / (luminance.first + 0.05),
        greaterThan(4.5),
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
