import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  testWidgets('只在授权回复显示采纳，回读后可取消，失去权限后只显示标记', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-reader');
    addTearDown(session.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    var allowed = true;
    var accepted = false;
    final pending = Completer<ResponseBody>();
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/accepted')) {
        accepted = jsonDecode(request.data as String)['accepted'] as bool;
        if (accepted) return pending.future;
        return ResponseBody.fromString('', 204);
      }
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      return authReply({
        'topic': {
          'id': 42,
          'can_accept': allowed,
          'accepted_answer': accepted
              ? {'post_id': 902, 'post_number': 2}
              : null,
        },
        'posts': [
          for (final number in [1, 2])
            {
              'id': 900 + number,
              'kind': 'post',
              'post_number': number,
              'html': '<p>楼层$number</p>',
            },
        ],
      });
    });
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
    final accept = find.byTooltip('采纳为解决方案');
    final undo = find.byTooltip('取消采纳');
    expect(accept, findsOneWidget);
    await tester.tap(accept);
    await tester.pump();
    expect(undo, findsNothing);
    await tester.tap(accept);
    pending.complete(ResponseBody.fromString('', 204));
    await tester.pumpAndSettle();
    expect(undo, findsOneWidget);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(accept, findsOneWidget);
    expect(accepted, isFalse);
    allowed = false;
    accepted = true;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('已采纳为解决方案'), findsOneWidget);
    expect(accept, findsNothing);
    expect(undo, findsNothing);
    expect(
      adapter.requests.where((item) => item.uri.path.endsWith('/accepted')),
      hasLength(2),
    );
  });
}
