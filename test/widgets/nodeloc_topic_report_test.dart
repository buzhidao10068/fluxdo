import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  testWidgets('身份切换后可重新举报同一帖子', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-token');
    addTearDown(session.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/read')) {
        return ResponseBody.fromString('', 204);
      }
      if (request.uri.path.endsWith('/report-reasons')) {
        return authReply({
          'reasons': [
            {'key': 'spam', 'value': '广告', 'report': true},
          ],
        });
      }
      if (request.uri.path.endsWith('/reports')) {
        return ResponseBody.fromString('', 204);
      }
      return authReply({
        'topic': {'id': 42, 'title': '举报状态测试'},
        'posts': [
          {
            'id': 100,
            'post_number': 1,
            'html': '<p>测试正文</p>',
            'can_report': true,
          },
        ],
      });
    });
    LocaleSettings.setLocale(AppLocale.zh);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: TranslationProvider(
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
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('举报帖子'), findsOneWidget);

    await tester.tap(find.text('举报帖子'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('广告'));
    await tester.tap(find.text('提交举报'));
    await tester.pumpAndSettle();
    expect(find.text('举报已提交'), findsOneWidget);
    expect(find.text('举报帖子'), findsNothing);

    session.setAnonymous();
    await tester.pumpAndSettle();
    session.setAccount(userId: 2, bearerToken: 'test-token');
    await tester.pumpAndSettle();

    expect(find.text('举报帖子'), findsOneWidget);
    expect(
      adapter.requests.where(
        (request) => request.uri.path.endsWith('/reports'),
      ),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });
}
