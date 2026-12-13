import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_drafts_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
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

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late _Adapter adapter;
  late NodeLocDraftsService service;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'token');
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  void useAdapter(Future<ResponseBody> Function(RequestOptions) respond) {
    adapter = _Adapter(respond);
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    service = NodeLocDraftsService(transport);
  }

  test('解析列表与详情并无损保留任意嵌套 JSON 和 nullable 字段', () async {
    final draft = {
      'key': 'new_topic:abc',
      'data': {
        'kind': 'lottery',
        'game': {
          'prizes': [
            {'name': '一等奖', 'count': 1},
          ],
          'unknown_future_value': null,
        },
        'poll_options': ['', '第二项'],
      },
      'updated_at': '2026-12-13T12:00:00+08:00',
      'revision': 3,
      'device': 'pc',
      'publish_at': null,
      'conflict': {'device': 'mobile', 'revision': 4},
      'expires_at': null,
    };
    useAdapter((request) async {
      if (request.method == 'GET' && request.uri.path.endsWith('/drafts')) {
        return _json({
          'drafts': [draft],
          'lifetime_days': 90,
          'limit': 50,
          'warn_days': 7,
        });
      }
      return _json({'draft': draft});
    });

    final list = await service.list();
    expect(list.drafts.single.toJson(), draft);
    expect(list.lifetimeDays, 90);
    expect(list.limit, 50);
    expect(list.warnDays, 7);
    expect((await service.get('new_topic:abc')).data, draft['data']);
    expect(() => list.drafts.single.data['x'] = true, throwsUnsupportedError);
    expect(
      () => (list.drafts.single.data['game'] as Map)['new'] = true,
      throwsUnsupportedError,
    );
  });

  test('PUT 首存使用 revision 0，回执更新 revision，key 作为单一路径段编码', () async {
    useAdapter(
      (request) async =>
          _json({'revision': 1, 'updated_at': '2026-12-13T12:01:00+08:00'}),
    );
    const key = 'new_topic:client?x=1#frag';
    const data = {
      'raw': 'body',
      'future': [
        null,
        false,
        1,
        {'x': 'y'},
      ],
    };

    final receipt = await service.save(key, data, device: 'pc', revision: 0);
    final request = adapter.requests.single;
    expect(request.method, 'PUT');
    expect(request.uri.pathSegments.last, key);
    expect(
      request.uri.toString(),
      contains('new_topic%3Aclient%3Fx%3D1%23frag'),
    );
    expect(jsonDecode(request.data as String), {
      'data': data,
      'device': 'pc',
      'revision': 0,
      'force': false,
    });
    expect(receipt.revision, 1);

    await service.save(key, data, device: 'pc', revision: receipt.revision);
    expect(jsonDecode(adapter.requests.last.data as String)['revision'], 1);
  });

  test('删除接受 204 空响应；冲突选择分别发送 held 和 current', () async {
    useAdapter((request) async {
      if (request.method == 'DELETE') return ResponseBody.fromString('', 204);
      return _json({'revision': 4, 'updated_at': 'updated'});
    });
    await service.delete('new_topic:abc');
    expect(adapter.requests.first.method, 'DELETE');
    expect(adapter.requests.first.uri.pathSegments.last, 'new_topic:abc');

    for (final choice in NodeLocDraftConflictChoice.values) {
      final receipt = await service.resolveConflict('new_topic:abc', choice);
      expect(receipt.revision, 4);
      expect(adapter.requests.last.method, 'POST');
      expect(adapter.requests.last.uri.path, endsWith('/conflict'));
      expect(jsonDecode(adapter.requests.last.data as String), {
        'use': choice.name,
      });
    }
  });

  test('409 draft_conflict 原样作为业务异常，不自动 force 或重试', () async {
    useAdapter(
      (request) async => ResponseBody.fromString(
        '{"error":{"code":"draft_conflict","message":"选择版本"}}',
        409,
      ),
    );
    await expectLater(
      service.save('new_topic:abc', const {}, device: 'pc', revision: 2),
      throwsA(
        isA<NodeLocApiException>()
            .having((error) => error.statusCode, 'status', 409)
            .having((error) => error.code, 'code', 'draft_conflict'),
      ),
    );
    expect(adapter.requests, hasLength(1));
    expect(jsonDecode(adapter.requests.single.data as String)['force'], false);
  });

  test('账号切换后丢弃迟到响应，未登录时不发请求', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    useAdapter((_) {
      started.complete();
      return pending.future;
    });
    final oldScope = session.scope;
    final result = service.list(scope: oldScope);
    await started.future;
    session.setAccount(userId: 43, bearerToken: 'new-token');
    pending.complete(_json({'drafts': []}));
    await expectLater(result, throwsA(isA<NodeLocStaleSessionException>()));
    expect(adapter.requests, hasLength(1));

    session.setAnonymous();
    await expectLater(service.list(), throwsStateError);
    expect(adapter.requests, hasLength(1));
  });
}
