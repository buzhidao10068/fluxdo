import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_node_notification.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_node_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_nodes_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Future<ResponseBody> Function(RequestOptions)? respond;
  bool joined = false;
  bool blocked = false;
  bool approvalRequired = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    if (respond != null) return respond!(options);
    final path = options.uri.path;
    if (path.endsWith('/membership')) {
      joined = !approvalRequired && options.method == 'PUT';
      return ResponseBody.fromString('', 204);
    }
    if (path.endsWith('/favorite')) {
      return _json({'favorite': options.method == 'PUT'});
    }
    if (path.endsWith('/block')) {
      blocked = options.method == 'PUT';
      return ResponseBody.fromString('', 204);
    }
    if (path.endsWith('/node-blocks')) {
      return _json({
        'nodes': [
          if (blocked)
            {
              'slug': 'debug',
              'name': '测试',
              'blocked_at': '2026-12-17T10:39:04+08:00',
            },
        ],
      });
    }
    if (path.endsWith('/notification')) {
      final level = (jsonDecode(options.data as String) as Map)['level'];
      return _json({'level': level, 'muted': level == 'muted'});
    }
    return _json({
      'node': {'id': 1, 'slug': 'debug', 'name': '测试', 'joined': joined},
      'permissions': {'create_topic': joined},
    });
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) =>
    ResponseBody.fromString(jsonEncode(body), 200);

// 屏蔽列表独立加载，以状态通知为准，不依赖 HTTP 拦截器的事件轮次。
Future<void> _waitUntil(
  NodeLocNodeDetailController controller,
  bool Function() predicate,
) async {
  final completed = Completer<void>();
  void check() {
    if (predicate() && !completed.isCompleted) completed.complete();
  }

  controller.addListener(check);
  try {
    check();
    await completed.future.timeout(const Duration(seconds: 5));
  } finally {
    controller.removeListener(check);
  }
}

void main() {
  late _Adapter adapter;
  late NodeLocSession session;
  late NodeLocNodesService service;
  late NodeLocNodeDetailController controller;
  setUp(() {
    adapter = _Adapter();
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-token');
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    service = NodeLocNodesService(transport);
    controller = NodeLocNodeDetailController(service, 'debug');
    addTearDown(() {
      controller.dispose();
      transport.close();
      session.dispose();
    });
  });

  test('三种关系分别写入和撤销，状态与通知互不覆盖', () async {
    await controller.refresh();
    await _waitUntil(
      controller,
      () => controller.relationValue(NodeLocNodeRelation.block) != null,
    );
    expect(controller.relationValue(NodeLocNodeRelation.favorite), isNull);
    for (final enabled in [true, false]) {
      await controller.setRelation(NodeLocNodeRelation.membership, enabled);
      expect(controller.detail?.node.joined, enabled);
      expect(controller.detail?.permissions.createTopic, enabled);
      await controller.setRelation(NodeLocNodeRelation.favorite, enabled);
      expect(controller.relationValue(NodeLocNodeRelation.favorite), enabled);
      await controller.setRelation(NodeLocNodeRelation.block, enabled);
      expect(controller.relationValue(NodeLocNodeRelation.block), enabled);
      expect(controller.detail?.node.joined, enabled);
      expect(controller.relationValue(NodeLocNodeRelation.favorite), enabled);
    }
    await controller.setNotification(NodeLocNodeNotificationLevel.muted);
    expect(controller.relationValue(NodeLocNodeRelation.block), false);
    for (final suffix in ['membership', 'favorite', 'block']) {
      final writes = adapter.requests
          .where((r) => r.uri.path.endsWith('/$suffix'))
          .toList();
      expect(writes.map((r) => r.method), ['PUT', 'DELETE']);
      expect(writes.every((r) => r.data == null), isTrue);
      expect(
        writes.every((r) => r.headers['authorization'] == 'Bearer test-token'),
        isTrue,
      );
    }
  });

  test('成员写入 204 后仍以回读为准，不虚构审批成功', () async {
    adapter.approvalRequired = true;
    await controller.setRelation(NodeLocNodeRelation.membership, true);
    expect(controller.detail?.node.joined, false);
    expect(controller.detail?.permissions.createTopic, false);
  });

  test('收藏响应字段缺失、类型错误和状态矛盾均拒绝', () async {
    for (final body in [
      {},
      {'favorite': 'true'},
      {'favorite': false},
    ]) {
      adapter.respond = (_) async => _json(body);
      await expectLater(
        service.setFavorite('debug', favorite: true, scope: session.scope),
        throwsFormatException,
      );
    }
    adapter.respond = (_) async => ResponseBody.fromString('', 204);
    await expectLater(
      service.setFavorite('debug', favorite: true, scope: session.scope),
      throwsA(isA<NodeLocProtocolException>()),
    );
    adapter.respond = (_) async => _json({});
    await expectLater(
      service.setMembership('debug', joined: true, scope: session.scope),
      throwsA(isA<NodeLocProtocolException>()),
    );
  });

  test('屏蔽列表只按 slug 回读并拒绝无效列表，不从通知推断', () async {
    for (final body in [
      {},
      {'nodes': null},
      {
        'nodes': [1],
      },
      {
        'nodes': [
          {'slug': ''},
        ],
      },
    ]) {
      adapter.respond = (_) async => _json(body);
      await expectLater(
        service.isNodeBlocked('debug', scope: session.scope),
        throwsFormatException,
      );
    }
    adapter.respond = (_) async => _json({
      'nodes': [
        {'slug': 'other', 'name': 'debug'},
      ],
    });
    expect(await service.isNodeBlocked('debug', scope: session.scope), false);
    adapter.respond = (_) async => _json({'nodes': []});
    expect(await service.isNodeBlocked('debug', scope: session.scope), false);
  });

  for (final status in [401, 403, 404, 429, 500]) {
    test('关系写入 $status 显示错误且不自动重放', () async {
      adapter.respond = (_) async => ResponseBody.fromString(
        '{"error":{"code":"denied","message":"拒绝操作"}}',
        status,
      );
      for (final relation in NodeLocNodeRelation.values) {
        await controller.setRelation(relation, true);
        expect(controller.relationError(relation), isA<NodeLocApiException>());
        expect(controller.isRelationPending(relation), false);
        expect(controller.relationValue(relation), isNull);
      }
      expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(3));
    });
  }

  for (final relation in NodeLocNodeRelation.values) {
    test('$relation 禁止重复提交，换号丢弃迟到响应', () async {
      final started = Completer<void>();
      final response = Completer<ResponseBody>();
      adapter.respond = (options) async {
        if (options.method == 'PUT') {
          started.complete();
          return response.future;
        }
        return _json({
          'node': {'id': 1, 'slug': 'debug', 'name': '新账号', 'joined': false},
          'nodes': [],
        });
      };
      final pending = controller.setRelation(relation, true);
      await started.future;
      await controller.setRelation(relation, true);
      expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
      session.setAccount(userId: 8, bearerToken: 'other-token');
      expect(controller.isRelationPending(relation), false);
      response.complete(
        relation == NodeLocNodeRelation.favorite
            ? _json({'favorite': true})
            : ResponseBody.fromString('', 204),
      );
      await pending;
      await controller.refresh();
      await _waitUntil(
        controller,
        () => controller.relationValue(NodeLocNodeRelation.block) != null,
      );
      expect(
        controller.relationValue(relation),
        relation == NodeLocNodeRelation.favorite ? isNull : false,
      );
      expect(controller.relationError(relation), isNull);
      session.setAnonymous();
      await controller.setRelation(relation, true);
      expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    });
  }

  test('屏蔽回读失败不伪装未屏蔽，且不影响节点详情', () async {
    adapter.respond = (options) async =>
        options.uri.path.endsWith('/node-blocks')
        ? ResponseBody.fromString('unavailable', 503)
        : _json({
            'node': {'id': 1, 'slug': 'debug', 'name': '测试'},
          });
    await controller.refresh();
    await _waitUntil(
      controller,
      () => controller.relationError(NodeLocNodeRelation.block) != null,
    );
    expect(controller.detail, isNotNull);
    expect(controller.error, isNull);
    expect(controller.relationValue(NodeLocNodeRelation.block), isNull);
    expect(controller.relationError(NodeLocNodeRelation.block), isNotNull);
  });
}
