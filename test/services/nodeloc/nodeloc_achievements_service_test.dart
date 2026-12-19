import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_achievement.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_users_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_achievements_controller.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object value) =>
    ResponseBody.fromString(jsonEncode(value), 200);

void main() {
  test('achievements endpoints parse showcase responses', () async {
    final requests = <RequestOptions>[];
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'token');
    addTearDown(session.dispose);
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: _Adapter((options) async {
        requests.add(options);
        if (options.uri.path == '/api/v1/achievements') {
          return _json({
            'showcase': ['weekly-helper'],
            'achievements': [
              {
                'key': 'weekly-helper',
                'name': 'Weekly helper',
                'tier': 2,
                'tier_name': '银级',
                'unlocked': true,
                'pinned': false,
                'current': 7,
                'target': 10,
              },
            ],
          });
        }
        return _json({
          'achievements': [
            {
              'key': 'weekly-helper',
              'name': 'Weekly helper',
              'tier': 2,
              'tier_name': '银级',
              'description': 'Helped others',
              'pinned': true,
            },
          ],
          'showcase': [
            {
              'key': 'weekly-helper',
              'name': 'Weekly helper',
              'tier': 2,
              'tier_name': '银级',
            },
          ],
        });
      }),
    );
    addTearDown(transport.close);
    final service = NodeLocUsersService(transport);

    final own = await service.achievements(scope: session.scope);
    expect(own.achievements.single.level, '银级');
    expect(own.achievements.single.pinned, isTrue);
    expect(own.achievements.single.current, 7);
    expect(own.achievements.single.target, 10);
    expect(own.showcase.single.key, 'weekly-helper');
    expect(
      NodeLocUserAchievements.fromJson({'showcase': []}).showcase,
      isEmpty,
    );
    final unpinned = NodeLocAchievements.fromJson({
      'showcase': <String>[],
      'achievements': [
        {'key': 'weekly-helper', 'name': 'Weekly helper', 'pinned': true},
      ],
    });
    expect(unpinned.achievements.single.pinned, isFalse);

    const username = 'name?with space';
    final other = await service.userAchievements(
      username,
      scope: session.scope,
    );
    expect(other.showcase.single.name, 'Weekly helper');
    expect(other.showcase.single.level, '银级');
    expect(other.achievements.single.level, '银级');
    expect(other.achievements.single.description, 'Helped others');
    expect(requests, hasLength(2));
    expect(requests[0].method, 'GET');
    expect(requests[0].uri.pathSegments.last, 'achievements');
    expect(requests[1].method, 'GET');
    expect(requests[1].uri.pathSegments, [
      'api',
      'v1',
      'users',
      username,
      'achievements',
    ]);
    expect(requests[1].uri.toString(), contains(Uri.encodeComponent(username)));
  });

  test('pin endpoints use encoded keys and 204 responses', () async {
    final requests = <RequestOptions>[];
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'token');
    addTearDown(session.dispose);
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'en',
      adapter: _Adapter((options) async {
        requests.add(options);
        return ResponseBody.fromString('', 204);
      }),
    );
    addTearDown(transport.close);
    final service = NodeLocUsersService(transport);
    const key = 'rank?special';

    await service.setAchievementPinned(key, true, scope: session.scope);
    await service.setAchievementPinned(key, false, scope: session.scope);

    expect(requests.map((request) => request.method), ['PUT', 'DELETE']);
    expect(requests.map((request) => request.uri.pathSegments), [
      ['api', 'v1', 'achievements', key, 'pin'],
      ['api', 'v1', 'achievements', key, 'pin'],
    ]);
    expect(
      requests.every(
        (request) => request.uri.toString().contains(Uri.encodeComponent(key)),
      ),
      isTrue,
    );
  });

  test(
    'replaced and disposed achievement requests cannot publish stale data',
    () async {
      final pending = <Completer<ResponseBody>>[];
      final arrived = List.generate(3, (_) => Completer<void>());
      final session = NodeLocSession(NodeLocSiteConfig.production)
        ..setAccount(userId: 7, bearerToken: 'token');
      addTearDown(session.dispose);
      final transport = NodeLocApiTransport(
        session: session,
        acceptLanguage: 'en',
        adapter: _Adapter((_) {
          final result = Completer<ResponseBody>();
          pending.add(result);
          arrived[pending.length - 1].complete();
          return result.future;
        }),
      );
      addTearDown(transport.close);
      final controller = NodeLocAchievementsController(
        NodeLocUsersService(transport),
        'reader',
        () => true,
      );
      var notifications = 0;
      controller.addListener(() => notifications++);

      final staleRefresh = controller.refresh();
      await arrived[0].future;
      final currentRefresh = controller.refresh();
      await arrived[1].future;
      expect(pending, hasLength(2));
      pending[1].complete(
        _json({
          'showcase': <String>[],
          'achievements': [
            {'key': 'new', 'name': 'Current', 'unlocked': true},
          ],
        }),
      );
      await currentRefresh;
      final notificationsBeforeStaleCompletion = notifications;
      pending[0].complete(
        _json({
          'showcase': <String>[],
          'achievements': [
            {'key': 'old', 'name': 'Stale', 'unlocked': true},
          ],
        }),
      );
      await staleRefresh;
      expect(controller.items.single.key, 'new');
      expect(notifications, notificationsBeforeStaleCompletion);

      final disposedRefresh = controller.refresh();
      await arrived[2].future;
      final notificationsBeforeDispose = notifications;
      controller.dispose();
      pending[2].complete(
        _json({
          'showcase': <String>[],
          'achievements': [
            {'key': 'late', 'name': 'Late', 'unlocked': true},
          ],
        }),
      );
      await disposedRefresh;
      expect(notifications, notificationsBeforeDispose);
    },
  );

  test(
    'account switch clears old achievements before loading public showcase',
    () async {
      final pending = <Completer<ResponseBody>>[];
      final arrived = List.generate(2, (_) => Completer<void>());
      final requests = <RequestOptions>[];
      final session = NodeLocSession(NodeLocSiteConfig.production)
        ..setAccount(userId: 7, bearerToken: 'account-a');
      addTearDown(session.dispose);
      final transport = NodeLocApiTransport(
        session: session,
        acceptLanguage: 'en',
        adapter: _Adapter((options) {
          requests.add(options);
          final result = Completer<ResponseBody>();
          pending.add(result);
          arrived[pending.length - 1].complete();
          return result.future;
        }),
      );
      addTearDown(transport.close);
      final controller = NodeLocAchievementsController(
        NodeLocUsersService(transport),
        'reader',
        () => session.scope.userId == 7,
      );
      addTearDown(controller.dispose);
      final ownRefresh = controller.refresh();
      await arrived[0].future;
      session.setAccount(userId: 8, bearerToken: 'account-b');
      expect(controller.own, isNull);
      expect(controller.items, isEmpty);
      await arrived[1].future;
      expect(requests.map((request) => request.uri.path), [
        '/api/v1/achievements',
        '/api/v1/users/reader/achievements',
      ]);
      final loaded = Completer<void>();
      controller.addListener(() {
        if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
      });
      pending[1].complete(
        _json({
          'showcase': [
            {'key': 'public', 'name': 'Public'},
          ],
        }),
      );
      await loaded.future;
      pending[0].complete(
        _json({
          'showcase': ['private'],
          'achievements': [
            {'key': 'private', 'name': 'Old account', 'unlocked': true},
          ],
        }),
      );
      await ownRefresh;
      expect(controller.own, isNull);
      expect(controller.items.single.key, 'public');
      expect(controller.canPin, isFalse);
    },
  );

  test(
    'full showcase rejects new and locked pins but allows unpinning',
    () async {
      final requests = <RequestOptions>[];
      var pinned = true;
      final session = NodeLocSession(NodeLocSiteConfig.production)
        ..setAccount(userId: 7, bearerToken: 'token');
      addTearDown(session.dispose);
      final transport = NodeLocApiTransport(
        session: session,
        acceptLanguage: 'en',
        adapter: _Adapter((options) async {
          requests.add(options);
          if (options.method == 'DELETE') {
            pinned = false;
            return ResponseBody.fromString('', 204);
          }
          return _json({
            'max_showcase': 1,
            'showcase': [if (pinned) 'existing'],
            'achievements': [
              {'key': 'existing', 'name': 'Existing', 'unlocked': true},
              {'key': 'new', 'name': 'New', 'unlocked': true},
              {'key': 'locked', 'name': 'Locked', 'unlocked': false},
            ],
          });
        }),
      );
      addTearDown(transport.close);
      final controller = NodeLocAchievementsController(
        NodeLocUsersService(transport),
        'reader',
        () => true,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final existing = controller.items[0];
      final newAchievement = controller.items[1];
      final locked = controller.items[2];
      expect(controller.canPinAchievement(existing), isTrue);
      expect(controller.canPinAchievement(newAchievement), isFalse);
      expect(controller.canPinAchievement(locked), isFalse);
      await controller.setPinned(newAchievement, true);
      await controller.setPinned(locked, true);
      expect(requests, hasLength(1));
      await controller.setPinned(existing, false);
      expect(requests.map((request) => request.method), [
        'GET',
        'DELETE',
        'GET',
      ]);
      expect(controller.items.first.pinned, isFalse);
      expect(controller.canPinAchievement(controller.items[1]), isTrue);
      expect(controller.canPinAchievement(controller.items[2]), isFalse);
    },
  );
}
