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
import 'package:fluxdo/pages/nodeloc_directory_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/utils/platform_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DirectoryAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString('{"nodes":[]}', 200);
  }

  @override
  void close({bool force = false}) => closed = true;
}

void main() {
  testWidgets('默认社区在启动、深链、后台恢复和退出时仅加载 NodeLoc 节点目录', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    addTearDown(() => PlatformUtils.debugDesktopOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _DirectoryAdapter();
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
        expect(find.byType(NodeLocDirectoryPage), findsOneWidget);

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
        throw StateError('目录以外不应创建 HTTP 客户端');
      },
    );

    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.origin, 'https://www.nodeloc.com');
    expect(request.uri.path, '/api/v1/nodes');
    expect(request.headers, isNot(contains(HttpHeaders.cookieHeader)));
    expect(request.headers, isNot(contains(HttpHeaders.authorizationHeader)));
    expect(unexpectedClientCreations, 0);
    expect(adapter.closed, isTrue);
  });
}
