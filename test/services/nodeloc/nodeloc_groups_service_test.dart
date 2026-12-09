import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_group.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_groups_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_groups_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object? body, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(body), status);

Map<String, Object?> _group([String name = 'Honorary']) => {
  'name': name,
  'display_name': '荣誉会员',
  'description': '介绍\n\n第二段',
  'member_count': 18,
  'join_policy': 'closed',
  'visibility': 'public',
  'mine': {
    'member': false,
    'owner': false,
    'pending': false,
    'expires_at': null,
  },
};

ResponseBody _members(int page, bool more, List<String> names) => _json({
  'members': [
    for (final name in names)
      {'username': name, 'name': null, 'avatar_url': null, 'owner': false},
  ],
  'page': page,
  'more': more,
});

NodeLocApiTransport _transport(_Adapter adapter, [NodeLocSession? session]) =>
    NodeLocApiTransport(
      apiBaseUrl: session == null ? 'https://www.nodeloc.com/api/v1' : null,
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('样本字段保留组名大小写、空头像和多段介绍，不虚构计数或用户 ID', () {
    final groups = NodeLocGroup.listFromJson({
      'groups': [_group(), _group('AFK')],
    });
    expect(groups.first.name, 'Honorary');
    expect(groups.first.description, '介绍\n\n第二段');
    expect(groups.first.joinPolicy, 'closed');
    expect(groups.first.member, isFalse);
    expect(NodeLocGroup.fromJson({'name': 'unknown'}).memberCount, isNull);
    final member = NodeLocGroupMember.fromJson({
      'username': 'sample',
      'name': null,
      'avatar_url': null,
      'joined_at': '2025-05-08T21:43:52.163334+08:00',
      'owner': true,
    });
    expect(member.name, isNull);
    expect(member.avatarUrl, isNull);
    expect(member.owner, isTrue);
    expect(
      member.joinedAt?.toUtc(),
      DateTime.utc(2025, 5, 8, 13, 43, 52, 163, 334),
    );
    expect(() => groups.clear(), throwsUnsupportedError);
    expect(
      () => NodeLocGroup.listFromJson({
        'groups': [{}],
      }),
      throwsFormatException,
    );
    expect(
      () => NodeLocGroup.detailFromJson({
        'group': {'name': 'x', 'mine': 1},
      }),
      throwsFormatException,
    );
    for (final page in [0, '1', null]) {
      expect(
        () => NodeLocGroupMembersPage.fromJson({
          'members': [],
          'page': page,
          'more': false,
        }),
        throwsFormatException,
      );
    }
    expect(
      () => NodeLocGroupMembersPage.fromJson({'members': [], 'page': 1}),
      throwsFormatException,
    );
  });

  test('目录、详情、成员路径保留大小写，page/q 编码一次，不附加 cursor', () async {
    final adapter = _Adapter((request) async {
      if (request.uri.path.endsWith('/members')) return _members(2, false, []);
      if (request.uri.path.endsWith('/groups')) {
        return _json({
          'groups': [_group()],
        });
      }
      return _json({'group': _group()});
    });
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final service = NodeLocGroupsService(transport);
    await service.list();
    await service.detail('Honorary');
    await service.members('Honorary', page: 2, query: ' C++ / 中文&? ');
    expect(adapter.requests.map((r) => r.uri.path), [
      '/api/v1/groups',
      '/api/v1/groups/Honorary',
      '/api/v1/groups/Honorary/members',
    ]);
    expect(adapter.requests.last.uri.queryParameters, {
      'page': '2',
      'q': 'C++ / 中文&?',
    });
    await service.detail('A 中文?');
    expect(adapter.requests.last.uri.pathSegments.last, 'A 中文?');
    await expectLater(service.detail('A / B'), throwsArgumentError);
  });

  test('分页失败保留已读成员，重试同页，成功去重并在 more=false 停止', () async {
    var attempts = 0;
    final adapter = _Adapter((r) async {
      if (!r.uri.path.endsWith('/members')) return _json({'group': _group()});
      if (r.queryParameters['page'] == 1) return _members(1, true, ['one']);
      if (++attempts == 1) {
        return _json({
          'error': {'code': 'temporary'},
        }, 500);
      }
      return _members(2, false, ['one', 'two']);
    });
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocGroupsController(
      NodeLocGroupsService(transport),
      groupName: 'Honorary',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.loadMore();
    expect(controller.members.map((m) => m.username), ['one']);
    expect(controller.membersError, isA<NodeLocApiException>());
    expect(controller.error, isNull);
    await controller.loadMore();
    expect(controller.members.map((m) => m.username), ['one', 'two']);
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(
      adapter.requests
          .where((r) => r.uri.path.endsWith('/members'))
          .map((r) => r.queryParameters['page']),
      [1, 2, 2],
    );
  });

  test('详情与成员独立；后续页隐私拒绝清空成员，恢复权限后从第 1 页重读', () async {
    var deny = false;
    final adapter = _Adapter((r) async {
      if (!r.uri.path.endsWith('/members')) return _json({'group': _group()});
      return deny
          ? _json({
              'error': {'message': '成员不可见'},
            }, 403)
          : _members(1, true, ['one']);
    });
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocGroupsController(
      NodeLocGroupsService(transport),
      groupName: 'Honorary',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    deny = true;
    await controller.loadMore();
    expect(controller.members, isEmpty);
    expect(controller.membersHidden, isTrue);
    expect(controller.group?.name, 'Honorary');
    deny = false;
    await controller.reloadMembers();
    expect(adapter.requests.last.queryParameters['page'], 1);
    expect(controller.members, hasLength(1));
  });

  test('服务端返回错误页码不推进页码，重试仍请求同页', () async {
    final adapter = _Adapter(
      (r) async => r.uri.path.endsWith('/members')
          ? _members(2, false, ['wrong'])
          : _json({'group': _group()}),
    );
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocGroupsController(
      NodeLocGroupsService(transport),
      groupName: 'Honorary',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.membersError, isA<FormatException>());
    expect(controller.members, isEmpty);
    await controller.loadMore();
    expect(adapter.requests.last.queryParameters['page'], 1);
  });

  test('账号切换同步清空详情和成员，延迟的旧身份响应不能回填', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-token');
    addTearDown(session.dispose);
    final oldMembers = Completer<ResponseBody>();
    final adapter = _Adapter((r) async {
      final authenticated = r.headers.containsKey('Authorization');
      if (r.uri.path.endsWith('/members')) {
        return authenticated
            ? oldMembers.future
            : _members(1, false, ['public']);
      }
      return _json({'group': _group(authenticated ? 'private' : 'public')});
    });
    final transport = _transport(adapter, session);
    addTearDown(transport.close);
    final controller = NodeLocGroupsController(
      NodeLocGroupsService(transport),
      groupName: 'Honorary',
    );
    addTearDown(controller.dispose);
    final first = controller.refresh();
    await _settle();
    final identity = controller.identity;
    session.setAnonymous();
    expect(controller.group, isNull);
    expect(controller.members, isEmpty);
    expect(controller.identity, isNot(same(identity)));
    oldMembers.complete(_members(1, false, ['secret']));
    await first;
    await _settle();
    expect(controller.group?.name, 'public');
    expect(controller.members.single.username, 'public');
  });

  test('目录错误可重试，释放控制器后不会接收延迟响应', () async {
    final response = Completer<ResponseBody>();
    var attempt = 0;
    final adapter = _Adapter(
      (r) async => ++attempt == 1
          ? _json({
              'error': {'message': '目录失败'},
            }, 500)
          : response.future,
    );
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocGroupsController(NodeLocGroupsService(transport));
    await controller.refresh();
    expect(controller.error, isA<NodeLocApiException>());
    final retry = controller.retryInfo();
    await _settle();
    controller.dispose();
    response.complete(
      _json({
        'groups': [_group()],
      }),
    );
    await retry;
    expect(controller.groups, isEmpty);
  });
}
