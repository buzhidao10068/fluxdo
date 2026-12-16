import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_topic.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  testWidgets('窄屏菜单回显四态，提交期间禁用，回读失败保留旧值，游客隐藏', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-reader');
    addTearDown(session.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    var actual = 'normal';
    var failRead = false;
    Completer<ResponseBody>? pending;
    final adapter = AuthAdapter((request) {
      if (request.uri.path.endsWith('/follow')) {
        actual = jsonDecode(request.data as String)['level'] as String;
        return pending?.future ?? ResponseBody.fromString('', 204);
      }
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      if (failRead) return authReply({}, 503);
      return authReply({
        'topic': {'id': 118875, 'notification_level': actual},
        'posts': [
          {'id': 1071557, 'post_number': 1, 'html': '<p>本文为测试内容</p>'},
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
            topicId: 118875,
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
    final labels = ['关注', '追踪', '普通', '静音'];
    var selected = '普通';
    for (var index = 0; index < labels.length; index++) {
      final label = labels[index];
      await tester.tap(find.byTooltip('主题关注：$selected'));
      await tester.pumpAndSettle();
      final items = tester
          .widgetList<CheckedPopupMenuItem<NodeLocTopicFollowLevel>>(
            find.byType(CheckedPopupMenuItem<NodeLocTopicFollowLevel>),
          );
      expect(items, hasLength(4));
      expect(items.where((item) => item.checked).single.value?.name, actual);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byType(CheckedPopupMenuItem<NodeLocTopicFollowLevel>).at(index),
      );
      await tester.pumpAndSettle();
      selected = label;
      expect(find.byTooltip('主题关注：$selected'), findsOneWidget);
    }
    pending = Completer<ResponseBody>();
    await tester.tap(find.byTooltip('主题关注：静音'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(CheckedPopupMenuItem<NodeLocTopicFollowLevel>).first,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('主题关注：静音'), findsOneWidget);
    await tester.tap(find.byTooltip('主题关注：静音'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byType(CheckedPopupMenuItem<NodeLocTopicFollowLevel>),
      findsNothing,
    );
    failRead = true;
    pending.complete(ResponseBody.fromString('', 204));
    await tester.pumpAndSettle();
    expect(find.text('未能确认主题关注状态，请刷新后重试'), findsOneWidget);
    expect(find.byTooltip('主题关注：静音'), findsOneWidget);
    failRead = false;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('主题关注：关注'), findsOneWidget);
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(find.byTooltip('主题关注：关注'), findsNothing);
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/follow')),
      hasLength(5),
    );
    expect(tester.takeException(), isNull);
  });
}
