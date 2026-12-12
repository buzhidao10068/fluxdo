import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_upload.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_upload_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions, Stream<Uint8List>?)
  respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    if (body != null) {
      await for (final _ in body) {
        // 消费真实请求流，触发 Dio 的上传进度回调。
      }
    }
    return respond(options, body);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _success({String url = '/uploads/original/image%20one.jpg'}) =>
    ResponseBody.fromString(
      jsonEncode({
        'upload': {
          'id': 321,
          'url': url,
          'width': 120,
          'height': 80,
          'image': true,
          'filename': 'my [photo].jpg',
          'size': 3,
        },
      }),
      201,
    );

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;

  setUp(() {
    session = NodeLocSession(
      NodeLocSiteConfig(
        siteOrigin: 'https://www.nodeloc.com',
        apiOrigin: 'https://api.nodeloc.com',
      ),
    )..setAccount(userId: 8, bearerToken: 'token');
  });

  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  MultipartFile file({int length = 3, String name = 'photo.jpg'}) =>
      MultipartFile.fromStream(
        () => Stream.value(Uint8List(length)),
        length,
        filename: name,
      );

  test('图片上传使用 file multipart，解析 site origin 与 Markdown', () async {
    late RequestOptions captured;
    var progressCalled = false;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((options, _) async {
        captured = options;
        return _success();
      }),
    );
    final upload = await NodeLocUploadService(transport)
        .upload(file: file(), onSendProgress: (_, _) => progressCalled = true);
    expect(captured.method, 'POST');
    expect(captured.uri.path, '/api/v1/uploads');
    expect(captured.contentType, startsWith('multipart/form-data; boundary='));
    expect((captured.data as FormData).files.single.key, 'file');
    expect((captured.data as FormData).fields, isEmpty);
    expect(progressCalled, isTrue);
    expect(upload.url.origin, 'https://www.nodeloc.com');
    expect(upload.url.path, '/uploads/original/image%20one.jpg');
    expect(
      upload.markdown,
      r'![my \[photo\].jpg](<https://www.nodeloc.com/uploads/original/image%20one.jpg>)',
    );
  });

  test('附件额外传 kind，单文件大小在请求前拒绝', () async {
    var calls = 0;
    late FormData captured;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((options, _) async {
        calls++;
        captured = options.data as FormData;
        return _success();
      }),
    );
    final service = NodeLocUploadService(transport);
    await service.upload(
      file: file(length: NodeLocUploadService.maxFileBytes),
      attachment: true,
    );
    expect(captured.fields, hasLength(1));
    expect(captured.fields.single.key, 'kind');
    expect(captured.fields.single.value, 'attachment');
    await expectLater(
      service.upload(file: file(length: NodeLocUploadService.maxFileBytes + 1)),
      throwsA(isA<NodeLocUploadTooLargeException>()),
    );
    expect(calls, 1);
  });

  test('非 201 与无效或外站 URL 拒绝', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_, _) async {
        calls++;
        if (calls == 1) return ResponseBody.fromString('{}', 200);
        return _success(url: '//evil.example/file');
      }),
    );
    final service = NodeLocUploadService(transport);
    await expectLater(
      service.upload(file: file()),
      throwsA(isA<NodeLocProtocolException>()),
    );
    await expectLater(
      service.upload(file: file()),
      throwsA(isA<NodeLocProtocolException>()),
    );
    expect(calls, 2);
  });

  test('附件正文生成下载链接并保留 URL 中的括号', () async {
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter(
        (_, _) async => ResponseBody.fromString(
          jsonEncode({
            'upload': {
              'id': 322,
              'url': '/uploads/report(1).pdf',
              'image': false,
              'filename': 'report [1]\nfinal.pdf',
              'size': 3,
            },
          }),
          201,
        ),
      ),
    );

    final upload = await NodeLocUploadService(transport)
        .upload(file: file(name: 'report.pdf'), attachment: true);

    expect(upload.width, isNull);
    expect(upload.height, isNull);
    expect(
      upload.markdown,
      r'[report \[1\] final.pdf](<https://www.nodeloc.com/uploads/report(1).pdf>)',
    );
  });

  test('离线后不自动重发，显式重试同一文件会重新读取流', () async {
    var calls = 0;
    var reads = 0;
    final selectedFile = MultipartFile.fromStream(
      () {
        reads++;
        return Stream.value(Uint8List.fromList([1, 2, 3]));
      },
      3,
      filename: 'photo.jpg',
    );
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((options, _) async {
        calls++;
        if (calls == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _success();
      }),
    );
    final service = NodeLocUploadService(transport);

    await expectLater(
      service.upload(file: selectedFile),
      throwsA(isA<NodeLocTransportException>()),
    );
    expect(calls, 1);
    expect(reads, 1);
    final uploaded = await service.upload(file: selectedFile);
    expect(uploaded.id, 321);
    expect(calls, 2);
    expect(reads, 2);
  });

  test('过期 token 通知当前会话失效并保留服务端错误', () async {
    final scope = session.scope;
    NodeLocSessionScope? unauthorized;
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      onUnauthorized: (value) => unauthorized = value,
      adapter: _Adapter((_, _) async {
        calls++;
        return ResponseBody.fromString(
          '{"error":{"code":"unauthorized","message":"会话已失效"}}',
          401,
        );
      }),
    );

    await expectLater(
      NodeLocUploadService(transport).upload(file: file()),
      throwsA(
        isA<NodeLocApiException>()
            .having((error) => error.statusCode, 'status', 401)
            .having((error) => error.code, 'code', 'unauthorized'),
      ),
    );
    expect(unauthorized, same(scope));
    expect(calls, 1);
  });

  test('附件权限拒绝、字段错误与额度限流原样透传且不重发', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_, _) async {
        calls++;
        if (calls == 1) {
          return ResponseBody.fromString(
            '{"error":{"code":"trust_level_too_low"}}',
            403,
          );
        }
        return ResponseBody.fromString(
          '{"error":{"code":"upload_daily_limit","fields":{"file":"limit"}}}',
          429,
          headers: {
            'retry-after': ['45'],
          },
        );
      }),
    );
    final service = NodeLocUploadService(transport);
    await expectLater(
      service.upload(file: file(), attachment: true),
      throwsA(
        isA<NodeLocApiException>().having(
          (error) => error.code,
          'code',
          'trust_level_too_low',
        ),
      ),
    );
    await expectLater(
      service.upload(file: file()),
      throwsA(
        isA<NodeLocApiException>()
            .having((error) => error.fields['file'], 'field', 'limit')
            .having(
              (error) => error.retryAfter,
              'retryAfter',
              const Duration(seconds: 45),
            ),
      ),
    );
    expect(calls, 2);
  });

  test('主动取消透传且不重试', () async {
    final started = Completer<void>();
    final response = Completer<ResponseBody>();
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_, _) {
        calls++;
        started.complete();
        return response.future;
      }),
    );
    final cancellation = CancelToken();
    final pending = NodeLocUploadService(transport)
        .upload(file: file(), cancelToken: cancellation);
    final assertion = expectLater(
      pending,
      throwsA(isA<NodeLocTransportException>()),
    );
    await started.future;
    cancellation.cancel('user');
    await assertion;
    expect(calls, 1);
  });

  test('账号切换取消旧上传并拒收结果', () async {
    final started = Completer<void>();
    final response = Completer<ResponseBody>();
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_, _) {
        calls++;
        started.complete();
        return response.future;
      }),
    );
    final pending = NodeLocUploadService(transport).upload(file: file());
    final assertion = expectLater(
      pending,
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await started.future;
    session.setAccount(userId: 9, bearerToken: 'new-token');
    response.complete(_success());
    await assertion;
    expect(calls, 1);
  });

  test('匿名、空文件及错误资源地址在不安全时拒绝', () async {
    var calls = 0;
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_, _) async {
        calls++;
        return _success(url: '/\\evil.example/file');
      }),
    );
    final service = NodeLocUploadService(transport);
    await expectLater(
      service.upload(file: file(length: 0)),
      throwsArgumentError,
    );
    session.setAnonymous();
    await expectLater(service.upload(file: file()), throwsStateError);
    expect(calls, 0);

    expect(
      () => NodeLocUpload.fromJson({
        'upload': {
          'id': 1,
          'url': '/\\evil/file',
          'image': true,
          'filename': 'x',
          'size': 1,
        },
      }, transport.site),
      throwsFormatException,
    );
  });
}
