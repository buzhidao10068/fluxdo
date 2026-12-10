import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_auth.dart';
import 'package:fluxdo/pages/nodeloc_auth_page.dart';
import 'package:fluxdo/pages/nodeloc_invites_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;
import '../services/nodeloc/nodeloc_invites_test.dart' show personalInvites;

void main() {
  late NodeLocSession session;
  late NodeLocAuthController auth;
  late AuthAdapter adapter;
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'fixture-token');
    adapter = AuthAdapter(
      (r) => authReply(
        r.uri.path.endsWith('/invites/me')
            ? personalInvites()
            : {'invites': []},
      ),
    );
    auth = NodeLocAuthController(
      session: session,
      store: InMemorySecretStore(),
      createTransport: (session, language) => NodeLocApiTransport(
        session: session,
        acceptLanguage: language,
        adapter: adapter,
      ),
      clearCache: (_) async {},
    );
  });
  tearDown(() {
    auth.dispose();
    session.dispose();
  });
  Future<void> open(WidgetTester tester, {bool account = false}) async {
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
            home: account
                ? NodeLocAuthPage(auth: auth)
                : NodeLocInvitesPage(auth: auth),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('空列表和空邀请码正常显示，没有创建控件', (tester) async {
    await open(tester);
    expect(find.text('暂无邀请码'), findsOneWidget);
    expect(find.text('已邀请人数'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('暂无邀请记录'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('暂无邀请记录'), findsOneWidget);
    expect(find.text('创建邀请链接'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
  });

  testWidgets('非空未知对象不伪装为空，不生成邀请链接', (tester) async {
    adapter.respond = (r) => authReply(
      r.uri.path.endsWith('/me')
          ? {
              'overview': <String, dynamic>{},
              'code': 'private',
              'invite_code': {'unknown': true},
            }
          : {
              'invites': [
                {'future_id': 8, 'use_count': 2},
              ],
            },
    );
    await open(tester);
    expect(find.text('暂无邀请码'), findsNothing);
    expect(find.text('暂无邀请记录'), findsNothing);
    expect(find.text('未知邀请码'), findsOneWidget);
    expect(find.textContaining('无过期时间'), findsNothing);
    expect(find.textContaining('不限'), findsNothing);
    expect(find.text('private'), findsNothing);
    expect(find.text('已邀请人数'), findsNothing);
  });

  testWidgets('已确认的非空邀请和个人对象显示状态与计数', (tester) async {
    adapter.respond = (r) => authReply(
      r.uri.path.endsWith('/me')
          ? {
              'code': 'SAMPLE1',
              'invite_code': {
                'code': 'SAMPLE1',
                'custom': false,
                'aliases': [],
                'can_change': true,
                'next_change_at': null,
                'aliases_full': false,
                'min_length': 4,
                'max_length': 20,
                'cooldown_days': 30,
                'max_aliases': 5,
              },
              'overview': {
                'invited': 1,
                'effective': 0,
                'pending_count': 1,
                'month_invited': 1,
                'month_effective': 0,
                'friends': [
                  {
                    'username': 'sample-user',
                    'stage': 'pending',
                    'joined_at': '2026-12-08T09:59:39.08664+08:00',
                    'expires_at': '2026-12-15T09:59:39.08664+08:00',
                    'can_remind': true,
                  },
                ],
                'board': [],
              },
            }
          : {
              'invites': [
                {
                  'code': 'GENERAL1',
                  'node_id': 318,
                  'max_uses': null,
                  'use_count': 20,
                  'expires_at': null,
                  'created_at': '2026-11-30T10:26:52.85419+08:00',
                  'personal': false,
                  'requires_review': false,
                  'revoked': false,
                },
                {
                  'code': 'REVOKED1',
                  'node_id': 318,
                  'max_uses': null,
                  'use_count': 0,
                  'expires_at': '2026-12-07T10:26:38.938788+08:00',
                  'created_at': '2026-11-30T10:26:38.938828+08:00',
                  'personal': false,
                  'requires_review': false,
                  'revoked': true,
                },
              ],
            },
    );
    await open(tester);
    expect(find.text('邀请码：SAMPLE1'), findsOneWidget);
    expect(find.text('邀请码类型：系统生成'), findsOneWidget);
    expect(find.text('允许修改：是'), findsOneWidget);
    expect(find.text('sample-user'), findsOneWidget);
    expect(find.textContaining('pending'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('已撤销'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('已撤销'), findsOneWidget);
    expect(find.textContaining('过期时间：2026-12-07 10:26'), findsOneWidget);
    expect(find.textContaining('未撤销'), findsOneWidget);
    expect(find.textContaining('无过期时间'), findsOneWidget);
    expect(find.textContaining('已使用 20/不限'), findsOneWidget);
    expect(find.text('创建邀请链接'), findsNothing);
    expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
  });
  testWidgets('可修改邀请码时先检查可用性再保存并显示结果', (tester) async {
    adapter.respond = (r) {
      if (r.uri.path.endsWith('/invites/me')) {
        return authReply({
          ...personalInvites(),
          'code': 'DEFAULT',
          'invite_code': {
            'code': 'DEFAULT',
            'custom': false,
            'can_change': true,
            'min_length': 4,
            'max_length': 20,
          },
        });
      }
      if (r.uri.path.endsWith('/code/check')) {
        return authReply({'code': 'CUSTOM1', 'available': true});
      }
      if (r.method == 'PUT') {
        return authReply({
          'invite_code': {
            'code': 'CUSTOM1',
            'custom': true,
            'aliases': ['DEFAULT'],
            'can_change': false,
            'blocked': 'cooldown',
            'next_change_at': '2027-01-09T15:30:49.661728+08:00',
            'min_length': 4,
            'max_length': 20,
            'cooldown_days': 30,
            'max_aliases': 5,
          },
        });
      }
      return authReply({'invites': []});
    };
    await open(tester);
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'CUSTOM1');
    await tester.pump();
    final saveButton = find.ancestor(
      of: find.text('保存邀请码'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNotNull);
    await tester.ensureVisible(find.text('保存邀请码'));
    await tester.tap(find.text('保存邀请码'));
    await tester.pumpAndSettle();
    expect(
      adapter.requests.map((r) => '${r.method} ${r.uri.path}'),
      containsAllInOrder([
        'GET /api/v1/invites/code/check',
        'PUT /api/v1/invites/code',
      ]),
    );
    expect(find.text('邀请码已更新：CUSTOM1'), findsOneWidget);
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    expect(
      adapter.requests.where((r) => r.uri.path.endsWith('/code/check')),
      hasLength(1),
    );
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('权限未知或处于冷却时不开放自定义码输入', (tester) async {
    adapter.respond = (r) => authReply(
      r.uri.path.endsWith('/invites/me')
          ? {
              ...personalInvites(),
              'invite_code': {
                'code': 'CUSTOM1',
                'custom': true,
                'can_change': false,
                'blocked': 'cooldown',
                'next_change_at': '2027-01-09T15:30:49.661728+08:00',
              },
            }
          : {'invites': []},
    );
    await open(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('冷却中'), findsOneWidget);
    expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
  });

  testWidgets('账号页只显示已登录邀请入口', (tester) async {
    auth.user = const NodeLocAuthUser(id: 42, username: 'tester');
    await open(tester, account: true);
    expect(find.text('我的邀请'), findsOneWidget);
    await tester.tap(find.text('我的邀请'));
    await tester.pumpAndSettle();
    expect(find.text('个人邀请概览'), findsOneWidget);
  });

  testWidgets('匿名账号没有邀请入口，直接打开邀请页也不发请求', (tester) async {
    session.setAnonymous();
    await open(tester, account: true);
    expect(find.text('我的邀请'), findsNothing);
    await open(tester);
    expect(find.text('个人邀请概览'), findsNothing);
    expect(adapter.requests, isEmpty);
  });

  testWidgets('切换账号立即隐藏个人数据，不以新账号自动重载', (tester) async {
    await open(tester);
    expect(find.text('已邀请人数'), findsOneWidget);
    final before = adapter.requests.length;
    session.setAccount(userId: 43, bearerToken: 'other-test-token');
    await tester.pumpAndSettle();
    expect(find.text('已邀请人数'), findsNothing);
    expect(find.text('暂无邀请码'), findsNothing);
    expect(find.text('个人邀请概览'), findsNothing);
    expect(adapter.requests, hasLength(before));
  });

  testWidgets('个人邀请权限失败不影响列表，重试后恢复', (tester) async {
    adapter.respond = (r) => r.uri.path.endsWith('/me')
        ? authReply({'error': 'denied'}, 403)
        : authReply({'invites': []});
    await open(tester);
    expect(find.text('暂无邀请码'), findsNothing);
    expect(find.text('暂无邀请记录'), findsOneWidget);
    final before = adapter.requests.length;
    adapter.respond = (_) => authReply(personalInvites());
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无邀请码'), findsOneWidget);
    expect(adapter.requests, hasLength(before + 1));
    expect(adapter.requests.last.uri.path, '/api/v1/invites/me');
  });
}
