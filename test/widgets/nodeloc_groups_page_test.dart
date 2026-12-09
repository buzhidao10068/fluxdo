import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_groups_page.dart';
import 'package:fluxdo/pages/nodeloc_user_profile_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:material_ui/material_ui.dart';

final class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool denyMembers = false;
  bool denyInfo = false;
  bool paginatedMembers = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    if (paginatedMembers && options.uri.path.endsWith('/members')) {
      final page = options.queryParameters['page'] as int;
      return ResponseBody.fromString(
        jsonEncode({
          'members': [
            {
              'username': page == 1 ? 'first' : 'second',
              'name': null,
              'avatar_url': null,
            },
          ],
          'page': page,
          'more': page == 1,
        }),
        200,
      );
    }
    if (options.uri.path.contains('/users/')) {
      return ResponseBody.fromString('{}', 404);
    }
    if (options.uri.path.endsWith('/members')) {
      return denyMembers
          ? ResponseBody.fromString('{"error":{"message":"不可见"}}', 403)
          : ResponseBody.fromString(
              '{"members":[],"page":1,"more":false}',
              200,
            );
    }
    if (denyInfo) return ResponseBody.fromString('{}', 500);
    final group = {
      'name': 'Honorary',
      'display_name': '荣誉会员',
      'description': '组介绍',
      'member_count': 18,
      'join_policy': 'closed',
    };
    return ResponseBody.fromString(
      jsonEncode(
        options.uri.path.endsWith('/groups')
            ? {
                'groups': [group],
              }
            : {'group': group},
      ),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _open(
  WidgetTester tester,
  _Adapter adapter, {
  String? groupName,
}) async {
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocGroupsPage(
          groupName: groupName,
          createTransport: (language) => NodeLocApiTransport(
            acceptLanguage: language,
            apiBaseUrl: 'https://www.nodeloc.com/api/v1',
            adapter: adapter,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('窄屏显示空头像和用户名，加载末页后停止，成员打开 NodeLoc 资料', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final adapter = _Adapter()..paginatedMembers = true;
    await _open(tester, adapter, groupName: 'Honorary');
    expect(find.text('first'), findsOneWidget);
    await tester.tap(find.text('加载更多成员'));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
    expect(find.text('加载更多成员'), findsNothing);
    expect(adapter.requests.last.uri.queryParameters, {'page': '2'});
    await tester.tap(find.text('second'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NodeLocUserProfilePage>(find.byType(NodeLocUserProfilePage))
          .username,
      'second',
    );
  });

  testWidgets('目录进入详情，显示成员空态；关闭组不显示加入及旧活动管理入口', (tester) async {
    final adapter = _Adapter();
    await _open(tester, adapter);
    expect(find.text('荣誉会员'), findsOneWidget);
    await tester.tap(find.text('荣誉会员'));
    await tester.pumpAndSettle();
    expect(find.text('组介绍'), findsOneWidget);
    expect(find.text('暂无成员'), findsOneWidget);
    expect(find.text('非开放用户组'), findsOneWidget);
    for (final label in ['加入用户组', '离开用户组', '申请加入', '活动', '提及', '权限']) {
      expect(find.text(label), findsNothing);
    }
    expect(adapter.requests.map((r) => r.uri.path), [
      '/api/v1/groups',
      '/api/v1/groups/Honorary',
      '/api/v1/groups/Honorary/members',
    ]);
    expect(adapter.requests.last.uri.queryParameters, {'page': '1'});
  });

  testWidgets('成员隐私拒绝仍显示组介绍，重试只重读成员', (tester) async {
    final adapter = _Adapter()..denyMembers = true;
    await _open(tester, adapter, groupName: 'Honorary');
    expect(find.text('组介绍'), findsOneWidget);
    expect(find.text('此用户组的成员列表不可见'), findsOneWidget);
    adapter.denyMembers = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无成员'), findsOneWidget);
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/Honorary')),
      hasLength(1),
    );
  });

  testWidgets('目录和详情错误各自呈现；详情重试不重读成员', (tester) async {
    final adapter = _Adapter()..denyInfo = true;
    await _open(tester, adapter);
    expect(find.text('用户组目录加载失败'), findsOneWidget);
    await _open(tester, adapter, groupName: 'Honorary');
    expect(find.text('用户组详情加载失败'), findsOneWidget);
    expect(find.text('暂无成员'), findsOneWidget);
    adapter.denyInfo = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('组介绍'), findsOneWidget);
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/members')),
      hasLength(1),
    );
  });
}
