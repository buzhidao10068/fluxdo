import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_node.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_directory_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_nodes_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

NodeLocApiTransport _transport(
  Future<ResponseBody> Function(RequestOptions options) respond,
) => NodeLocApiTransport(
  apiBaseUrl: 'https://www.nodeloc.com/api/v1',
  acceptLanguage: 'zh-CN',
  adapter: _Adapter(respond),
);

Map<String, Object?> _page(
  List<Map<String, Object?>> nodes, [
  String? cursor,
]) => {'nodes': nodes, 'next_cursor': ?cursor};

void main() {
  test('首屏显式传空 cursor；后续搜索页沿用 q 并透传 cursor', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1
          ? _json(
              _page([
                {'id': 1, 'slug': 'cloud', 'name': '云服务'},
              ], 'opaque +/cursor=='),
            )
          : _json(
              _page([
                {'id': 2, 'parent_id': 1, 'slug': 'vps', 'name': 'VPS'},
              ]),
            );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);

    controller.setQuery('云');
    await controller.refresh();
    expect(requests.single.uri.queryParameters, {'q': '云', 'cursor': ''});
    expect(controller.entries.map((entry) => entry.node.slug), ['cloud']);

    await controller.loadMore();
    expect(requests.last.uri.queryParameters, {
      'q': '云',
      'cursor': 'opaque +/cursor==',
    });
    expect(controller.entries.map((entry) => entry.node.slug), [
      'cloud',
      'vps',
    ]);
    expect(controller.entries.last.depth, 1);
    expect(controller.hasMore, isFalse);
  });

  test('分页失败可重试；同级顺序稳定且缺失父节点显示在根层', () async {
    final cursors = <String>[];
    final transport = _transport((options) async {
      cursors.add(options.uri.queryParameters['cursor']!);
      if (cursors.length == 1) {
        return _json(
          _page([
            {'id': 11, 'parent_id': 99, 'slug': 'child', 'name': 'Child'},
            {'id': 12, 'slug': 'other', 'name': 'Other'},
          ], 'next'),
        );
      }
      if (cursors.length == 2) {
        return ResponseBody.fromString('unavailable', 503);
      }
      return _json(
        _page([
          {'id': 99, 'slug': 'cloud', 'name': 'Parent'},
          {'id': 11, 'parent_id': 99, 'slug': 'child', 'name': 'Edited Child'},
          {'id': 13, 'slug': 'third', 'name': 'Third'},
        ], 'next'),
      );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    expect(controller.entries.map((entry) => entry.node.id), [11, 12]);
    expect(controller.entries.first.depth, 0);
    await controller.loadMore();
    expect(controller.loadMoreFailed, isFalse);
    expect(controller.entries.map((entry) => entry.node.id), [12, 99, 11, 13]);
    expect(controller.entries[2].depth, 1);
    expect(controller.entries[2].node.name, 'Edited Child');
    expect(cursors, ['', 'next', 'next']);
    expect(controller.hasMore, isFalse);
  });

  test('更换关键词立即清空旧目录并丢弃旧请求', () async {
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final newComplete = Completer<void>();
    final transport = _transport((options) async {
      if (options.uri.queryParameters['q'] == 'old') {
        oldStarted.complete();
        return oldResponse.future;
      }
      return _json(
        _page([
          {'id': 2, 'slug': 'new', 'name': 'New'},
        ]),
      );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (controller.entries.firstOrNull?.node.slug == 'new' &&
          !newComplete.isCompleted) {
        newComplete.complete();
      }
    });

    controller.setQuery('old');
    final oldLoad = controller.refresh();
    await oldStarted.future;
    controller.setQuery('new');
    expect(controller.entries, isEmpty);
    expect(controller.hasMore, isFalse);
    await newComplete.future;
    oldResponse.complete(
      _json(
        _page([
          {'id': 1, 'slug': 'old', 'name': 'Old'},
        ], 'old-cursor'),
      ),
    );
    await oldLoad;

    expect(controller.entries.map((entry) => entry.node.slug), ['new']);
    expect(controller.hasMore, isFalse);
  });

  test('切换账号清空旧目录，旧分页返回后不能污染匿名结果', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-account');
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final anonymousLoaded = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (options.uri.queryParameters['cursor'] == 'member-next') {
          oldStarted.complete();
          return oldResponse.future;
        }
        return _json(
          options.headers.containsKey('authorization')
              ? _page([
                  {'id': 1, 'slug': 'member', 'name': '会员节点'},
                ], 'member-next')
              : _page([
                  {'id': 2, 'slug': 'public', 'name': '公开节点'},
                ]),
        );
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (!controller.isLoading &&
          controller.entries.firstOrNull?.node.slug == 'public' &&
          !anonymousLoaded.isCompleted) {
        anonymousLoaded.complete();
      }
    });

    await controller.refresh();
    expect(controller.entries.single.node.slug, 'member');
    final oldLoad = controller.loadMore();
    await oldStarted.future;
    session.setAnonymous();
    expect(controller.entries, isEmpty);
    expect(controller.hasMore, isFalse);
    await anonymousLoaded.future;
    oldResponse.complete(
      _json(
        _page([
          {'id': 3, 'slug': 'private', 'name': '旧账号节点'},
        ], 'old-next'),
      ),
    );
    await oldLoad;

    expect(controller.entries.single.node.slug, 'public');
    expect(controller.hasMore, isFalse);
    expect(controller.loadMoreFailed, isFalse);
    expect(requests.last.uri.queryParameters, {'cursor': ''});
    expect(requests.last.headers, isNot(contains('authorization')));
  });

  test('严格解析必需节点字段和 next_cursor 类型', () {
    expect(
      () => NodeLocNode.fromJson({'id': '7', 'slug': 'vps', 'name': 'VPS'}),
      throwsFormatException,
    );
    expect(
      () => NodeLocNodePage.fromJson({'nodes': [], 'next_cursor': 7}),
      throwsFormatException,
    );
  });
}
