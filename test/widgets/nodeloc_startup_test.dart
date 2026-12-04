import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/main.dart';
import 'package:fluxdo/pages/nodeloc_topics_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/utils/platform_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TopicsAdapter implements HttpClientAdapter {
  _TopicsAdapter({this.response = '{"topics":[]}'});

  final String response;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(response, 200);
  }

  @override
  void close({bool force = false}) => closed = true;
}

void main() {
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
