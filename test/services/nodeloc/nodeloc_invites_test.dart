import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_invites.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_invites_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_invites_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

Map<String, dynamic> personalInvites() => {
  'code': null,
  'invite_code': null,
  'overview': {
    'invited': 0,
    'effective': 0,
    'pending_count': 0,
    'earned': 0,
    'earned_second': 0,
    'pending': 0,
    'month_invited': 0,
    'month_effective': 0,
    'rewards': {'inviter': 0, 'welcome': 20, 'monthly_cap': 50},
    'milestones': [],
    'friends': [],
    'board': [],
    'standing': 0,
  },
};

void main() {
  test(
    'preserves unknown fields and distinguishes empty from missing data',
    () {
      final raw = personalInvites();
      final personal = NodeLocPersonalInvites.fromJson(raw);
      expect(personal.hasNoCode, isTrue);
      expect(personal.count(NodeLocInviteCount.invited), 0);
      expect(personal.raw, raw);
      (raw['overview'] as Map)['invited'] = 100;
      expect(personal.count(NodeLocInviteCount.invited), 0);
      expect(
        () => (personal.overview['rewards'] as Map).clear(),
        throwsUnsupportedError,
      );

      final missing = NodeLocPersonalInvites.fromJson({
        'overview': <String, dynamic>{},
      });
      expect(missing.hasNoCode, isFalse);
      expect(missing.count(NodeLocInviteCount.invited), isNull);
      expect(NodeLocInvites.fromJson({'invites': []}).items, isEmpty);

      final list = NodeLocInvites.fromJson({
        'invites': [
          {
            'future': {'x': 1},
          },
        ],
      });
      expect(list.items, hasLength(1));
      expect(
        () => (list.items.single.raw['future'] as Map).clear(),
        throwsUnsupportedError,
      );

      for (final invalid in [
        null,
        {},
        {'invites': null},
        {'invites': {}},
      ]) {
        expect(() => NodeLocInvites.fromJson(invalid), throwsFormatException);
      }
      for (final invalid in [
        null,
        {},
        {'overview': null},
        {
          'overview': {'invited': '0'},
        },
        {
          'overview': {'invited': -1},
        },
      ]) {
        expect(
          () => NodeLocPersonalInvites.fromJson(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test('parses invite states, personal objects and extra fields', () {
    final invites = NodeLocInvites.fromJson({
      'invites': [
        {
          'code': 'SAMPLEA',
          'node_id': 318,
          'max_uses': null,
          'use_count': 20,
          'expires_at': null,
          'created_at': '2026-11-30T10:26:52.85419+08:00',
          'personal': false,
          'requires_review': false,
          'revoked': false,
          'future': {'retained': true},
        },
        {
          'code': 'SAMPLEB',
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
    });
    expect(invites.items, hasLength(2));
    expect(invites.items.first.useCount, 20);
    expect(invites.items.first.expiresAt, isNull);
    expect(invites.items.first.revoked, isFalse);
    expect(invites.items.first.raw['future']['retained'], isTrue);
    expect(invites.items[1].expiresAt, isNotNull);
    expect(invites.items[1].revoked, isTrue);

    final personal = NodeLocPersonalInvites.fromJson({
      'code': 'SAMPLEA',
      'invite_code': {
        'code': 'SAMPLEA',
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
            'id': 20001,
            'username': 'sample-user',
            'name': '',
            'avatar_url': null,
            'joined_at': '2026-12-08T09:59:39.08664+08:00',
            'stage': 'pending',
            'level_name': 'Bronze',
            'sub_invites': 0,
            'earned': 0,
            'second': 0,
            'pending': 100,
            'capped': false,
            'can_remind': true,
            'reminded_at': null,
            'expires_at': '2026-12-15T09:59:39.08664+08:00',
          },
        ],
        'board': [
          {
            'rank': 1,
            'username': 'leader',
            'name': 'Leader',
            'avatar_url': null,
            'effective': 101,
            'me': false,
          },
        ],
        'rewards': {'welcome': 20},
        'milestones': [],
      },
    });
    expect(personal.inviteCode?.code, 'SAMPLEA');
    expect(personal.inviteCode?.canChange, isTrue);
    expect(personal.friends.single.stage, 'pending');
    expect(personal.friends.single.canRemind, isTrue);
    expect(personal.friends.single.expiresAt, contains('2026-12-15'));
    expect(personal.board.single.effective, 101);
    expect(
      () => (personal.friends.single.raw as Map).clear(),
      throwsUnsupportedError,
    );
  });

  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocApiTransport transport;
  late NodeLocInvitesController controller;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'test-token');
    adapter = AuthAdapter(
      (r) => authReply(
        r.uri.path.endsWith('/me') ? personalInvites() : {'invites': []},
      ),
    );
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    controller = NodeLocInvitesController(NodeLocInvitesService(transport));
  });

  tearDown(() {
    controller.dispose();
    transport.close();
    session.dispose();
  });

  test(
    'reads only the confirmed GET endpoints with the current session',
    () async {
      await controller.refresh();
      expect(adapter.requests.map((r) => r.uri.path).toSet(), {
        '/api/v1/invites',
        '/api/v1/invites/me',
      });
      expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
      expect(
        adapter.requests.every(
          (r) =>
              r.headers['Authorization'] ==
              session.apiAuthorization(r.uri, session.scope),
        ),
        isTrue,
      );
      expect(adapter.requests.first.uri.queryParameters, {'limit': '10'});
      expect(adapter.requests.last.uri.queryParameters, isEmpty);
      expect(controller.invites.value!.items, isEmpty);
      expect(controller.personal.value!.hasNoCode, isTrue);
    },
  );

  test(
    'keeps endpoint errors independent and retries after recovery',
    () async {
      for (final status in [401, 403, 500]) {
        adapter.respond = (r) => r.uri.path.endsWith('/me')
            ? authReply(personalInvites())
            : authReply({'error': 'denied'}, status);
        await controller.refresh();
        expect(controller.invites.value, isNull);
        expect(
          (controller.invites.error as NodeLocApiException).statusCode,
          status,
        );
        expect(controller.personal.value, isNotNull);
        adapter.respond = (_) => authReply({'invites': []});
        await controller.loadInvites();
        expect(controller.invites.error, isNull);
        expect(controller.invites.value, isNotNull);
      }

      adapter.respond = (r) => r.uri.path.endsWith('/me')
          ? authReply(personalInvites())
          : ResponseBody.fromString(
              '{}',
              429,
              headers: {
                'retry-after': ['60'],
              },
            );
      await controller.refresh();
      expect(controller.invites.canRetry, isFalse);
      final inviteRequests = adapter.requests
          .where((r) => r.uri.path == '/api/v1/invites')
          .length;
      final meRequests = adapter.requests
          .where((r) => r.uri.path == '/api/v1/invites/me')
          .length;
      await controller.refresh();
      expect(
        adapter.requests.where((r) => r.uri.path == '/api/v1/invites'),
        hasLength(inviteRequests),
      );
      expect(
        adapter.requests.where((r) => r.uri.path.endsWith('/me')),
        hasLength(meRequests + 1),
      );
      expect(controller.personal.value, isNotNull);
    },
  );

  test(
    'invalidates data on account changes and ignores delayed responses',
    () async {
      await controller.refresh();
      final delayed = Completer<ResponseBody>();
      adapter.respond = (_) => delayed.future;
      final loading = controller.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final before = adapter.requests.length;
      session.setAccount(userId: 43, bearerToken: 'other-test-token');
      expect(controller.invalidated, isTrue);
      expect(controller.invites.value, isNull);
      expect(controller.personal.value, isNull);
      delayed.complete(authReply(personalInvites()));
      await loading;
      await controller.refresh();
      expect(controller.personal.value, isNull);
      expect(controller.personal.error, isNull);
      expect(adapter.requests, hasLength(before));
    },
  );

  test('checks availability and saves only with the current account', () async {
    adapter.respond = (request) {
      if (request.uri.path.endsWith('/invites/me')) {
        return authReply({
          ...personalInvites(),
          'invite_code': {
            'code': 'DEFAULT',
            'custom': false,
            'can_change': true,
            'min_length': 4,
            'max_length': 20,
          },
        });
      }
      if (request.uri.path.endsWith('/code/check')) {
        return authReply({'code': 'CUSTOM1', 'available': true});
      }
      if (request.method == 'PUT') {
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

    await controller.loadPersonal();
    expect(await controller.saveCode('CUSTOM1'), isTrue);
    final check = adapter.requests.firstWhere(
      (r) => r.method == 'GET' && r.uri.path.endsWith('/code/check'),
    );
    expect(check.uri.queryParameters, {'code': 'CUSTOM1'});
    final put = adapter.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.uri.path, '/api/v1/invites/code');
    expect(jsonDecode(put.data as String), {'code': 'CUSTOM1'});
    expect(
      put.headers['Authorization'],
      session.apiAuthorization(put.uri, session.scope),
    );
    expect(controller.savedCode, 'CUSTOM1');
    expect(controller.personal.value?.inviteCode?.custom, isTrue);
    expect(controller.personal.value?.inviteCode?.blocked, 'cooldown');
    expect(controller.personal.value?.inviteCode?.cooldownDays, 30);
  });

  test(
    'does not refresh the personal code or submit again while saving',
    () async {
      final checking = Completer<ResponseBody>();
      adapter.respond = (request) {
        if (request.uri.path.endsWith('/invites/me')) {
          return authReply({
            ...personalInvites(),
            'invite_code': {'code': 'DEFAULT', 'can_change': true},
          });
        }
        if (request.uri.path.endsWith('/code/check')) return checking.future;
        if (request.method == 'PUT') {
          return authReply({
            'invite_code': {'code': 'CUSTOM1', 'can_change': false},
          });
        }
        return authReply({'invites': []});
      };

      await controller.loadPersonal();
      final saving = controller.saveCode('CUSTOM1');
      await controller.refresh();
      expect(await controller.saveCode('CUSTOM2'), isFalse);
      expect(
        adapter.requests.where((r) => r.uri.path.endsWith('/invites/me')),
        hasLength(1),
      );
      expect(controller.invites.value, isNotNull);

      checking.complete(authReply({'code': 'CUSTOM1', 'available': true}));
      expect(await saving, isTrue);
      expect(controller.personal.value?.code, 'CUSTOM1');
    },
  );

  test(
    'does not save unavailable codes or codes without confirmed permission',
    () async {
      adapter.respond = (request) {
        if (request.uri.path.endsWith('/invites/me')) {
          return authReply({
            ...personalInvites(),
            'invite_code': {
              'code': 'DEFAULT',
              'can_change': true,
              'min_length': 4,
              'max_length': 20,
            },
          });
        }
        if (request.uri.path.endsWith('/code/check')) {
          return authReply({'code': 'TAKEN', 'available': false});
        }
        return authReply({'invites': []});
      };
      await controller.loadPersonal();
      expect(await controller.saveCode('TAKEN'), isFalse);
      expect(controller.lastCodeAvailable, isFalse);
      expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);

      adapter.requests.clear();
      adapter.respond = (request) => request.uri.path.endsWith('/invites/me')
          ? authReply({
              ...personalInvites(),
              'invite_code': {'code': 'DEFAULT'},
            })
          : authReply({'invites': []});
      await controller.loadPersonal();
      expect(await controller.saveCode('CUSTOM1'), isFalse);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'GET');
    },
  );

  test(
    'does not issue PUT when the account changes during availability check',
    () async {
      adapter.respond = (request) => request.uri.path.endsWith('/invites/me')
          ? authReply({
              ...personalInvites(),
              'invite_code': {'code': 'DEFAULT', 'can_change': true},
            })
          : authReply({'invites': []});
      await controller.loadPersonal();
      final delayed = Completer<ResponseBody>();
      adapter.respond = (request) => request.uri.path.endsWith('/code/check')
          ? delayed.future
          : authReply({'invites': []});
      final saving = controller.saveCode('CUSTOM1');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      session.setAccount(userId: 43, bearerToken: 'other-test-token');
      delayed.complete(authReply({'code': 'CUSTOM1', 'available': true}));
      expect(await saving, isFalse);
      expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
    },
  );

  test('anonymous sessions reject reads without making a request', () async {
    await controller.refresh();
    session.setAnonymous();
    expect(controller.personal.value, isNull);
    final before = adapter.requests.length;
    await expectLater(
      NodeLocInvitesService(transport).list(scope: session.scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(adapter.requests, hasLength(before));
  });
}
