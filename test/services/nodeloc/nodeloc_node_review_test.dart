import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_node_review.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_node_review_service.dart';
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

ResponseBody _json(Object body, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(body), status);

Map<String, Object?> _queue({List<Object?> items = const []}) => {
  'counts': {
    'approved': 0,
    'ignored': 0,
    'pending': items.length,
    'rejected': 0,
  },
  'items': items,
  'kind_counts': {},
  'next_before': null,
  'reputation_penalty_max': 20,
};

void main() {
  test('解析用户提供的空队列并保留队列计数', () {
    final queue = NodeLocNodeReviewQueue.fromJson(_queue());

    expect(queue.counts, {
      'approved': 0,
      'ignored': 0,
      'pending': 0,
      'rejected': 0,
    });
    expect(queue.items, isEmpty);
    expect(queue.kindCounts, isEmpty);
    expect(queue.nextBefore, isNull);
    expect(queue.reputationPenaltyMax, 20);
  });

  test('保留未确认结构的条目，但拒绝无效计数', () {
    final item = {
      'future_field': [1, 2],
    };
    final queue = NodeLocNodeReviewQueue.fromJson(_queue(items: [item]));
    expect(queue.items.single, item);
    expect(
      () => NodeLocNodeReviewQueue.fromJson({
        ..._queue(),
        'counts': {'approved': '0', 'ignored': 0, 'pending': 0, 'rejected': 0},
      }),
      throwsFormatException,
    );
  });

  test('审核队列只读取节点审核端点并绑定发起时账号', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-token');
    addTearDown(session.dispose);
    final adapter = _Adapter((_) async => _json(_queue()));
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    addTearDown(transport.close);

    final queue = await NodeLocNodeReviewService(transport)
        .list('buzhidaoblog', scope: session.scope);

    expect(queue.items, isEmpty);
    expect(adapter.requests.single.method, 'GET');
    expect(
      adapter.requests.single.uri.path,
      '/api/v1/nodes/buzhidaoblog/review',
    );
    expect(
      adapter.requests.single.headers['Authorization'],
      'Bearer test-token',
    );
  });
}
