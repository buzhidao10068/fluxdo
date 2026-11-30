import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? body,
  )
  respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    final response = respond(options, body);
    if (cancelFuture == null) return response;
    return Future.any([
      response,
      cancelFuture.then<ResponseBody>(
        (_) => throw DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          message: 'Request cancelled',
        ),
      ),
    ]);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _response(
  int status, {
  String body = '',
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(body, status, headers: headers);

NodeLocApiTransport _transport(
  Future<ResponseBody> Function(RequestOptions, Stream<Uint8List>?) respond,
) => NodeLocApiTransport(
  apiBaseUrl: 'https://www.nodeloc.com/api/v1',
  acceptLanguage: 'zh-CN',
  adapter: _Adapter(respond),
);

void main() {
  test('JSON 请求设置版本基址和语言并解码成功响应', () async {
    late RequestOptions captured;
    final transport = _transport((options, _) async {
      captured = options;
      return _response(200, body: '{"ok":true}');
    });
    addTearDown(transport.close);

    expect(await transport.requestJson('GET', '/topics'), {'ok': true});
    expect(captured.uri.path, '/api/v1/topics');
    expect(captured.headers['accept-language'], 'zh-CN');
    expect(captured.headers['accept'], 'application/json');
    expect(captured.followRedirects, isFalse);
  });

  test('204 空响应返回 null', () async {
    final transport = _transport((_, _) async => _response(204));
    addTearDown(transport.close);

    expect(await transport.requestJson('POST', '/auth/logout'), isNull);
  });

  test('成功状态缺少响应 JSON 时抛协议异常', () async {
    final transport = _transport((_, _) async => _response(200));
    addTearDown(transport.close);

    await expectLater(
      transport.requestJson('GET', '/topics'),
      throwsA(isA<NodeLocProtocolException>()),
    );
  });

  test('保留完整结构化错误字段、扩展字段和 request id', () async {
    final transport = _transport(
      (_, _) async => _response(
        422,
        body: jsonEncode({
          'error': {
            'code': 'validation_failed',
            'message': '请检查字段',
            'fields': {
              'title': ['不能为空'],
            },
            'request': {'trace': 'abc'},
          },
        }),
        headers: {
          'x-request-id': ['req-123'],
        },
      ),
    );
    addTearDown(transport.close);

    try {
      await transport.requestJson('POST', '/topics', body: {'title': ''});
      fail('预期抛出业务错误');
    } on NodeLocApiException catch (error) {
      expect(error.statusCode, 422);
      expect(error.code, 'validation_failed');
      expect(error.message, '请检查字段');
      expect(error.fields['title'], ['不能为空']);
      expect(error.error?.details['request'], {'trace': 'abc'});
      expect(error.requestId, 'req-123');
      expect(error.responseBody, contains('validation_failed'));
    }
  });

  test('错误体缺字段及非 JSON 响应都保留 HTTP 状态且不误判协议错误', () async {
    for (final testCase in [
      (status: 401, body: '{"error":{}}', hasError: true),
      (status: 403, body: 'forbidden', hasError: false),
      (status: 404, body: '{"error":null}', hasError: false),
      (status: 500, body: '<html>upstream error</html>', hasError: false),
    ]) {
      final transport = _transport(
        (_, _) async => _response(testCase.status, body: testCase.body),
      );
      try {
        await expectLater(
          transport.requestJson('GET', '/resource'),
          throwsA(
            isA<NodeLocApiException>()
                .having((error) => error.statusCode, 'status', testCase.status)
                .having(
                  (error) => error.error != null,
                  'structured error present',
                  testCase.hasError,
                ),
          ),
        );
      } finally {
        transport.close();
      }
    }
  });

  test('429 暴露 Retry-After，不重放 JSON 写请求', () async {
    var requestCount = 0;
    final transport = _transport((_, _) async {
      requestCount++;
      return _response(
        429,
        body: '{"error":{"code":"rate_limited"}}',
        headers: {
          'retry-after': ['17'],
        },
      );
    });
    addTearDown(transport.close);

    await expectLater(
      transport.requestJson('POST', '/topics', body: {'title': 'new'}),
      throwsA(
        isA<NodeLocApiException>().having(
          (error) => error.retryAfter,
          'retry delay',
          const Duration(seconds: 17),
        ),
      ),
    );
    expect(requestCount, 1);
  });

  test('Retry-After 的 HTTP 日期及无效值安全处理', () async {
    final transport = _transport(
      (_, _) async => _response(
        503,
        headers: {
          'retry-after': ['Mon, 30 Nov 2026 00:00:00 GMT'],
        },
      ),
    );
    addTearDown(transport.close);
    await expectLater(
      transport.requestJson('GET', '/topics'),
      throwsA(
        isA<NodeLocApiException>().having(
          (error) => error.retryAfter,
          'retry delay',
          isNotNull,
        ),
      ),
    );

    final invalid = _transport(
      (_, _) async => _response(
        503,
        headers: {
          'retry-after': ['soon'],
        },
      ),
    );
    addTearDown(invalid.close);
    await expectLater(
      invalid.requestJson('GET', '/topics'),
      throwsA(
        isA<NodeLocApiException>().having(
          (error) => error.retryAfter,
          'retry delay',
          isNull,
        ),
      ),
    );
  });

  test('离线错误与 HTTP API 错误分开建模', () async {
    final transport = _transport((_, _) async {
      throw DioException(
        requestOptions: RequestOptions(path: '/topics'),
        type: DioExceptionType.connectionError,
      );
    });
    addTearDown(transport.close);

    await expectLater(
      transport.requestJson('GET', '/topics'),
      throwsA(isA<NodeLocTransportException>()),
    );
  });

  test('连接超时单独包装为传输异常', () async {
    final transport = _transport((options, _) async {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
      );
    });
    addTearDown(transport.close);

    await expectLater(
      transport.requestJson('GET', '/topics'),
      throwsA(
        isA<NodeLocTransportException>().having(
          (error) => (error.cause as DioException).type,
          'Dio failure type',
          DioExceptionType.connectionTimeout,
        ),
      ),
    );
  });

  test('multipart 边界及发送进度独立于 JSON 路径工作', () async {
    final form = FormData.fromMap({'title': 'hello'});
    var progressCalled = false;
    late RequestOptions captured;
    final transport = _transport((options, body) async {
      captured = options;
      expect(body, isNotNull);
      await body!.drain<void>();
      return _response(200, body: '{"id":4}');
    });
    addTearDown(transport.close);

    expect(
      await transport.uploadMultipart(
        'POST',
        '/uploads',
        formData: form,
        onSendProgress: (_, _) => progressCalled = true,
      ),
      {'id': 4},
    );
    expect(captured.contentType, startsWith('multipart/form-data; boundary='));
    expect(progressCalled, isTrue);
  });

  test('可取消 multipart 请求以传输异常返回且不发起重试', () async {
    final token = CancelToken();
    final started = Completer<void>();
    var requestCount = 0;
    final transport = _transport((_, _) async {
      requestCount++;
      started.complete();
      return Completer<ResponseBody>().future;
    });
    addTearDown(transport.close);

    final request = transport.uploadMultipart(
      'POST',
      '/uploads',
      formData: FormData.fromMap({'title': 'hello'}),
      cancelToken: token,
    );
    await started.future;
    token.cancel('用户取消');
    await expectLater(request, throwsA(isA<NodeLocTransportException>()));
    expect(requestCount, 1);
  });

  test('阻止请求相对路径逃逸 API 基址', () async {
    var requestCount = 0;
    final transport = _transport((_, _) async {
      requestCount++;
      return _response(200, body: '{}');
    });
    addTearDown(transport.close);

    await expectLater(
      transport.requestJson('GET', '/../../other-api'),
      throwsArgumentError,
    );
    expect(requestCount, 0);
  });
}
