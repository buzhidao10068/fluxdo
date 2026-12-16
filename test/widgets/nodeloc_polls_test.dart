import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';

import '../fixtures/nodeloc_poll.dart';
import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _html =
    '<p>单选，不允许改票</p>'
    '<div class=poll data-poll=poll><ul><li>1</li><li>2</li></ul></div>';

Future<AuthAdapter> _show(
  WidgetTester tester,
  List<Object?> polls, {
  bool signedIn = true,
  String html = _html,
  ResponseBody Function()? write,
}) async {
  final session = NodeLocSession(NodeLocSiteConfig.production);
  if (signedIn) session.setAccount(userId: 58513, bearerToken: 'test-session');
  addTearDown(session.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  final adapter = AuthAdapter((request) {
    switch (request.uri.path) {
      case '/api/v1/topics/122392':
        return authReply({
          'topic': {'id': 122392, 'closed': false},
          'permissions': {'moderate': false, 'reply': true},
          'posts': [
            {
              'id': 1108798,
              'post_number': 1,
              'author_id': 58513,
              'kind': 'post',
              'html': html,
            },
          ],
        });
      case '/api/v1/posts/1108798/polls':
        return authReply({'polls': polls});
      case '/api/v1/polls/141/votes':
        return write?.call() ?? authReply({'poll': nodeLocVotedPoll});
      default:
        return ResponseBody.fromString('', 204);
    }
  });
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocTopicDetailPage(
          topicId: 122392,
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
  return adapter;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  final submit = find.widgetWithText(FilledButton, '投票');
  testWidgets('正文按选项 ID 提交，作者可投，已投后按响应回显并禁止改票', (tester) async {
    final adapter = await _show(tester, [nodeLocOpenPoll]);
    expect(find.text('提交后不可改票'), findsOneWidget);
    expect(find.text('投票人和所选选项将公开'), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byType(RadioListTile<int>).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final request = adapter.requests.singleWhere(
      (item) => item.uri.path.endsWith('/votes'),
    );
    expect(jsonDecode(request.data as String), {
      'option_ids': [580],
    });
    expect(find.text('已投票'), findsOneWidget);
    expect(find.text('1 票'), findsOneWidget);
    expect(submit, findsNothing);
    expect(
      tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue,
      580,
    );
    expect(
      tester
          .widget<RadioListTile<int>>(find.byType(RadioListTile<int>).last)
          .enabled,
      isFalse,
    );
    await _close(tester);
  });

  testWidgets('投票收到 401 或 403 后按当前详情身份刷新权限', (tester) async {
    for (final status in [401, 403]) {
      final adapter = await _show(
        tester,
        [nodeLocOpenPoll],
        write: () => authReply({
          'error': {'code': 'forbidden'},
        }, status),
      );
      await tester.tap(find.byType(RadioListTile<int>).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(
        adapter.requests.where(
          (request) => request.uri.path.endsWith('/topics/122392'),
        ),
        hasLength(2),
      );
      expect(
        adapter.requests.where(
          (request) => request.uri.path.endsWith('/1108798/polls'),
        ),
        hasLength(2),
      );
      expect(find.text('暂不可投票'), findsOneWidget);
      await _close(tester);
    }
  });

  testWidgets('重开详情从网页 GET 样本回显已选项，无需提交', (tester) async {
    final adapter = await _show(tester, [nodeLocVotedPoll]);
    expect(find.text('已投票'), findsOneWidget);
    expect(find.text('1 票'), findsOneWidget);
    expect(
      tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue,
      580,
    );
    expect(submit, findsNothing);
    expect(find.widgetWithText(FilledButton, '修改投票'), findsNothing);
    final read = adapter.requests.singleWhere(
      (request) => request.uri.path.endsWith('/polls'),
    );
    expect(read.method, 'GET');
    expect(read.uri.path, '/api/v1/posts/1108798/polls');
    expect(
      adapter.requests.where((request) => request.uri.path.endsWith('/votes')),
      isEmpty,
    );
    await _close(tester);
  });

  testWidgets('游客和已关闭题只读，同帖多题按名称匹配并共享读取', (tester) async {
    final adapter = await _show(
      tester,
      [
        nodeLocOpenPoll,
        {...nodeLocOpenPoll, 'id': 142, 'name': 'other', 'closed': true},
      ],
      signedIn: false,
      html: '$_html<div class=poll data-poll=other></div>',
    );
    expect(find.text('暂不可投票'), findsOneWidget);
    expect(find.text('已关闭'), findsOneWidget);
    expect(submit, findsNothing);
    expect(
      adapter.requests.where((item) => item.uri.path.endsWith('/polls')),
      hasLength(1),
    );
    await _close(tester);
  });

  testWidgets('选项多选改票遵循服务端限制，隐藏计票，展示字段错误', (tester) async {
    final adapter = await _show(
      tester,
      [
        {
          ...nodeLocVotedPoll,
          'multiple': true,
          'max': 2,
          'max_choices': 2,
          'allow_change_vote': true,
          'can_change_vote': true,
          'results_visible': false,
        },
      ],
      write: () => authReply({
        'error': {
          'code': 'invalid',
          'fields': {'option_ids': '此选项已移除'},
        },
      }, 422),
    );
    final change = find.widgetWithText(FilledButton, '修改投票');
    expect(find.text('1 票'), findsNothing);
    expect(tester.widget<FilledButton>(change).onPressed, isNull);
    await tester.tap(find.byType(CheckboxListTile).last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(change);
    await tester.tap(change);
    await tester.pumpAndSettle();
    expect(find.text('此选项已移除'), findsOneWidget);
    final request = adapter.requests.singleWhere(
      (item) => item.uri.path.endsWith('/votes'),
    );
    expect(jsonDecode(request.data as String), {
      'option_ids': [580, 581],
    });
    await _close(tester);
  });

  testWidgets('空列表与异常字段分别显示', (tester) async {
    final polls = <Object?>[];
    await _show(tester, polls);
    expect(find.text('此帖暂无投票'), findsOneWidget);
    polls.add({...nodeLocOpenPoll, 'options': null});
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('投票数据有误，请刷新后重试'), findsOneWidget);
    expect(submit, findsNothing);
    await _close(tester);
  });

  testWidgets('普通正文不请求投票', (tester) async {
    final adapter = await _show(tester, [], html: '<p>普通帖</p>');
    expect(
      adapter.requests.where((item) => item.uri.path.endsWith('/polls')),
      isEmpty,
    );
    await _close(tester);
  });
}
