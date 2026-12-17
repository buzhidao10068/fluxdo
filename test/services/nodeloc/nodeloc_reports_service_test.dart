import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_report.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_reports_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    await requestStream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  late NodeLocSession session;
  late _Adapter adapter;
  late NodeLocReportsService service;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-account');
    adapter = _Adapter((options) async {
      if (options.method == 'GET') {
        return _json({
          'reasons': [
            {
              'key': 'spam',
              'label': '广告引流',
              'value': '广告引流',
              'report': true,
              'moderate': true,
              'other': false,
            },
            {
              'key': 'other',
              'label': '其他',
              'value': '其他',
              'report': true,
              'moderate': true,
              'other': true,
            },
            {
              'key': 'moderator_only',
              'label': '仅供审核',
              'report': false,
              'moderate': true,
              'other': false,
            },
          ],
        });
      }
      return ResponseBody.fromString('', 204);
    });
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    service = NodeLocReportsService(transport);
    addTearDown(transport.close);
    addTearDown(session.dispose);
  });

  test('从服务端读取举报原因并按契约提交 reason 和可选 note', () async {
    final reasons = await service.getReasons(
      scope: session.scope,
      cancelToken: CancelToken(),
      languageTag: 'zh-CN',
    );
    expect(
      reasons.map(
        (reason) => (reason.reason, reason.label, reason.requiresNote),
      ),
      [('spam', '广告引流', false), ('other', '其他', true)],
    );
    expect(adapter.requests.first.queryParameters, {'lang': 'zh-CN'});
    await service.report(
      postId: 42,
      reason: 'other',
      note: '  具体说明  ',
      scope: session.scope,
      cancelToken: CancelToken(),
    );
    final request = adapter.requests.last;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/posts/42/reports');
    expect(jsonDecode(request.data as String), {
      'reason': 'other',
      'note': '具体说明',
    });
    expect(request.headers['authorization'], 'Bearer test-account');
  });

  test('空、重复或非法举报原因会被拒绝', () {
    for (final value in <Object?>[
      {'reasons': []},
      {
        'reasons': [
          {'reason': 'spam'},
          {'reason': 'spam'},
        ],
      },
      {
        'reasons': [
          {'reason': 'spam', 'requires_note': 'yes'},
        ],
      },
    ]) {
      expect(
        () => NodeLocReportReason.listFromJson(value),
        throwsFormatException,
      );
    }
  });

  test('仅保留服务端明确允许举报的原因', () {
    final reasons = NodeLocReportReason.listFromJson({
      'reasons': [
        {'key': 'missing'},
        {'key': 'disabled', 'report': false},
        {'key': 'enabled', 'report': true},
      ],
    });
    expect(reasons.map((reason) => reason.reason), ['enabled']);
    expect(
      () => NodeLocReportReason.listFromJson({
        'reasons': [
          {'key': 'missing'},
          {'key': 'disabled', 'report': false},
        ],
      }),
      throwsFormatException,
    );
  });

  test('保留服务端字段错误并拒绝未登录写入', () async {
    adapter = _Adapter(
      (_) async => _json({
        'error': {
          'code': 'invalid_reason',
          'message': '原因无效',
          'fields': {
            'reason': ['不支持'],
          },
        },
      }, 422),
    );
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    service = NodeLocReportsService(transport);
    addTearDown(transport.close);
    await expectLater(
      service.report(
        postId: 42,
        reason: 'spam',
        scope: session.scope,
        cancelToken: CancelToken(),
      ),
      throwsA(
        isA<NodeLocApiException>()
            .having((error) => error.statusCode, 'status', 422)
            .having((error) => error.fields, 'fields', {
              'reason': ['不支持'],
            }),
      ),
    );
    session.setAnonymous();
    await expectLater(
      service.report(
        postId: 42,
        reason: 'spam',
        scope: session.scope,
        cancelToken: CancelToken(),
      ),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
  });

  test('帖子举报权限只接受明确的 true', () {
    for (final value in [null, false, 'true', 1, true]) {
      final post = NodeLocTopicPost.fromJson({
        'id': 1,
        'post_number': 1,
        'html': '<p>x</p>',
        'can_report': ?value,
      });
      expect(post.canReport, value == true);
    }
  });
}
