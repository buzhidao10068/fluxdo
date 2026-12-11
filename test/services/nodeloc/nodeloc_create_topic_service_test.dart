import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_node_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_create_topic_service.dart';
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

NodeLocNodeDetail _detail({bool? allowed = true, int minTags = 1}) =>
    NodeLocNodeDetail.fromJson({
      'node': {'id': 1, 'slug': 'vps', 'name': 'VPS'},
      'posting': {
        'min_tags': minTags,
        'tags_restricted': true,
        'tag_options': ['vps', 'help'],
      },
      'permissions': {'create_topic': allowed},
    });

NodeLocNodeDetail _restrictedWithoutOptions() => NodeLocNodeDetail.fromJson({
  'node': {'id': 1, 'slug': 'vps', 'name': 'VPS'},
  'posting': {'min_tags': 0, 'tags_restricted': true},
  'permissions': {'create_topic': true},
});

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 2, bearerToken: 'token');
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  test('POST topics 仅发送规定 JSON 字段并识别 held 和 topic_id', () async {
    late RequestOptions request;
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter((options) async {
        request = options;
        return ResponseBody.fromString('{"held":true,"topic_id":23}', 201);
      }),
    );
    final result = await NodeLocCreateTopicService(transport).create(
      node: 'vps',
      title: '标题',
      raw: '正文',
      tags: [' vps '],
      detail: _detail(),
    );
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/topics');
    expect(jsonDecode(request.data as String), {
      'node': 'vps',
      'title': '标题',
      'raw': '正文',
      'tags': ['vps'],
    });
    expect(result.held, isTrue);
    expect(result.topicId, 23);
  });

  test('拒绝权限、标签不足和明确受限非法标签时不发送请求', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter((_) async {
        calls++;
        return ResponseBody.fromString('{}', 201);
      }),
    );
    final service = NodeLocCreateTopicService(transport);
    Future<void> create(NodeLocNodeDetail detail, List<String> tags) =>
        service.create(
          node: 'vps',
          title: '标题',
          raw: '正文',
          tags: tags,
          detail: detail,
        );
    await expectLater(
      create(_detail(allowed: false), ['vps']),
      throwsA(isA<NodeLocCreateTopicDeniedException>()),
    );
    await expectLater(
      create(_detail(), []),
      throwsA(isA<NodeLocCreateTopicTagsException>()),
    );
    await expectLater(
      create(_detail(minTags: 0), ['other']),
      throwsA(isA<NodeLocCreateTopicTagsException>()),
    );
    await expectLater(
      create(_detail(minTags: 0), ['other']),
      throwsA(isA<NodeLocCreateTopicTagsException>()),
    );
    expect(calls, 0);
  });

  test('受限标签规则未提供选项时不将其解释为空白名单', () async {
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter((_) async => ResponseBody.fromString('{}', 201)),
    );
    final result = await NodeLocCreateTopicService(transport).create(
      node: 'vps',
      title: '标题',
      raw: '正文',
      tags: ['custom'],
      detail: _restrictedWithoutOptions(),
    );
    expect(result.held, isFalse);
  });

  test('服务端字段错误原样保留', () async {
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter(
        (_) async => ResponseBody.fromString(
          '{"error":{"code":"validation_failed","fields":{"title":"invalid"}}}',
          422,
        ),
      ),
    );
    await expectLater(
      NodeLocCreateTopicService(transport).create(
        node: 'vps',
        title: '标题',
        raw: '正文',
        tags: ['vps'],
        detail: _detail(),
      ),
      throwsA(
        isA<NodeLocApiException>().having((e) => e.fields, 'fields', {
          'title': 'invalid',
        }),
      ),
    );
  });
}
