import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/download_service.dart';
import 'package:fluxdo/models/nodeloc_account_export.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_account_export_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

Map<String, dynamic> pendingExport() => {
  'id': 1,
  'status': 'pending',
  'created_at': '2026-12-10T19:24:34.43725+08:00',
  'ready_at': null,
  'expires_at': null,
};

Map<String, dynamic> readyExport({String? downloadUrl, DateTime? expiresAt}) =>
    {
      ...pendingExport(),
      'status': 'ready',
      'ready_at': '2026-12-10T19:24:57.620131+08:00',
      'expires_at':
          expiresAt?.toIso8601String() ?? '2026-12-17T19:24:57.620012+08:00',
      'size_bytes': 755,
      'download_url': downloadUrl ?? '/api/v1/me/export/1/download',
    };

class _PathProvider extends PathProviderPlatform {
  _PathProvider(this.path);
  final String path;

  @override
  Future<String?> getDownloadsPath() async => path;
}

void main() {
  test('瑙ｆ瀽宸茬‘璁ょ殑浠诲姟锛屾椂闂存寜瀹為檯鍋忕Щ鎹㈢畻锛屼繚鐣欐湭鐭ョ姸鎬', () {
    final raw = pendingExport();
    final task = NodeLocAccountExport.fromJson(raw);
    expect(task.id, 1);
    expect(task.isPending, isTrue);
    expect(
      task.createdAt.toUtc(),
      DateTime.utc(2026, 12, 10, 11, 24, 34, 437, 250),
    );
    expect(task.readyAt, isNull);
    expect(task.expiresAt, isNull);
    raw['status'] = 'future_state';
    final unknown = NodeLocAccountExport.fromJson(raw);
    expect(unknown.status, 'future_state');
    expect(unknown.isPending, isFalse);
    expect(task.status, 'pending');
  });

  test('涓嶆妸缂哄瓧娈点€侀敊璇被鍨嬫垨鏃犳晥鏃堕棿褰撴垚鏈夋晥浠诲姟', () {
    for (final raw in [
      null,
      <String, dynamic>{},
      {...pendingExport(), 'id': 0},
      {...pendingExport(), 'id': '1'},
      {...pendingExport(), 'status': ''},
      {...pendingExport(), 'created_at': null},
      {...pendingExport(), 'created_at': 'invalid'},
      {...pendingExport(), 'ready_at': false},
      {...pendingExport(), 'expires_at': ''},
      pendingExport()..remove('ready_at'),
    ]) {
      expect(() => NodeLocAccountExport.fromJson(raw), throwsFormatException);
    }
  });

  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocApiTransport transport;
  late NodeLocAccountExportService service;
  late Directory sandbox;
  late PathProviderPlatform originalPathProvider;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('nodeloc-export-test-');
    originalPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _PathProvider(sandbox.path);
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'sampleToken');
    adapter = AuthAdapter((_) => authReply({'export': pendingExport()}, 202));
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    service = NodeLocAccountExportService(transport);
  });

  tearDown(() {
    transport.close();
    session.dispose();
    PathProviderPlatform.instance = originalPathProvider;
    DownloadService.debugIsIOSOverride = null;
    sandbox.deleteSync(recursive: true);
  });

  test('璇诲彇寰呭鐞?灏辩华浠诲姟锛屽苟鍖哄垎鏃犱换鍔°€佹棤鏉冨拰闄愭祦', () async {
    adapter.respond = (_) => authReply({'export': pendingExport()});
    expect((await service.read(scope: session.scope)).status, 'pending');
    adapter.respond = (_) => authReply({'export': readyExport()});
    final ready = await service.read(scope: session.scope);
    expect(ready.status, 'ready');
    expect(
      ready.expiresAt?.toUtc(),
      DateTime.utc(2026, 12, 17, 11, 24, 57, 620, 12),
    );
    expect(ready.sizeBytes, 755);
    expect(ready.downloadUrl, '/api/v1/me/export/1/download');
    expect(adapter.requests.map((request) => request.method), ['GET', 'GET']);
    expect(
      adapter.requests.every(
        (request) =>
            request.uri.path == '/api/v1/me/export' &&
            request.headers['authorization'] == 'Bearer sampleToken',
      ),
      isTrue,
    );

    for (final status in [404, 403, 429]) {
      adapter.respond = (_) => authReply({
        'error': {'code': 'failure'},
      }, status);
      await expectLater(
        service.read(scope: session.scope),
        throwsA(
          isA<NodeLocApiException>().having(
            (error) => error.statusCode,
            'statusCode',
            status,
          ),
        ),
      );
    }
  });

  test('涓嬭浇浠呮帴鍙椾换鍔″浐瀹氳矾寰勪笌 ZIP 鍝嶅簲锛屾祦寮忎繚瀛樺苟淇濈暀瀹夊叏鏂囦欢鍚', () async {
    DownloadService.debugIsIOSOverride = false;
    const bytes = [0x50, 0x4b, 0x03, 0x04, 0x01, 0x02];
    adapter.respond = (request) async {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v1/me/export/1/download');
      expect(request.headers['authorization'], 'Bearer sampleToken');
      expect(request.headers['accept'], 'application/zip');
      expect(request.followRedirects, isFalse);
      return ResponseBody.fromBytes(
        Uint8List.fromList(bytes),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/zip'],
          'content-disposition': ['attachment; filename="nodeloc-export.zip"'],
        },
      );
    };
    final ready = NodeLocAccountExport.fromJson(
      readyExport(
        expiresAt: DateTime.now().toUtc().add(const Duration(days: 1)),
      ),
    );
    var progress = 0;
    final path = await service.download(
      export: ready,
      scope: session.scope,
      cancelToken: CancelToken(),
      onProgress: (received, _) => progress = received,
    );
    expect(p.basename(path), 'nodeloc-export.zip');
    expect(await File(path).readAsBytes(), bytes);
    expect(progress, greaterThan(0));
    expect(await Directory(sandbox.path).list().length, 1);
    expect(adapter.requests.single.uri.path, '/api/v1/me/export/1/download');
  });

  test('已过期的就绪导出在下载前拒绝，不发送请求或创建文件', () async {
    final expired = NodeLocAccountExport.fromJson(
      readyExport(
        expiresAt: DateTime.now().toUtc().subtract(const Duration(days: 1)),
      ),
    );
    expect(
      () => service.download(
        export: expired,
        scope: session.scope,
        cancelToken: CancelToken(),
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'NodeLoc 导出文件已过期',
        ),
      ),
    );
    expect(adapter.requests, isEmpty);
    expect(await sandbox.list().isEmpty, isTrue);
  });

  test('鎷掔粷閿欒涓嬭浇鍦板潃銆侀潪 ZIP 鍐呭銆佺己澶辨枃浠跺悕涓庨潪 200锛屼笖涓嶇暀涓嬫枃浠', () async {
    DownloadService.debugIsIOSOverride = false;
    final expiresAt = DateTime.now().toUtc().add(const Duration(days: 1));
    final ready = NodeLocAccountExport.fromJson(
      readyExport(expiresAt: expiresAt),
    );
    for (final url in [
      'https://evil.example/file.zip',
      '/api/v1/me/export/2/download',
      '/api/v1/me/export/1/download?next=https://evil.example',
    ]) {
      await expectLater(
        () => service.download(
          export: NodeLocAccountExport.fromJson(
            readyExport(downloadUrl: url, expiresAt: expiresAt),
          ),
          scope: session.scope,
          cancelToken: CancelToken(),
          onProgress: (_, _) {},
        ),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);

    for (final response in [
      ResponseBody.fromBytes(
        Uint8List.fromList([1, 2]),
        200,
        headers: {
          Headers.contentTypeHeader: ['text/csv'],
        },
      ),
      ResponseBody.fromBytes(
        Uint8List.fromList([1, 2]),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/zip'],
        },
      ),
      ResponseBody.fromBytes(Uint8List(0), 302),
      ResponseBody.fromBytes(Uint8List(0), 403),
    ]) {
      adapter.respond = (_) async => response;
      final before = adapter.requests.length;
      await expectLater(
        service.download(
          export: ready,
          scope: session.scope,
          cancelToken: CancelToken(),
          onProgress: (_, _) {},
        ),
        throwsA(
          response.statusCode == 200
              ? isA<NodeLocProtocolException>()
                    .having((error) => error.statusCode, 'statusCode', 200)
                    .having((error) => error.cause, 'cause', isFormatException)
              : isA<NodeLocApiException>().having(
                  (error) => error.statusCode,
                  'statusCode',
                  response.statusCode,
                ),
        ),
      );
      expect(adapter.requests, hasLength(before + 1));
    }
    expect(await Directory(sandbox.path).list().isEmpty, isTrue);
    expect(
      adapter.requests.every((request) => request.followRedirects == false),
      isTrue,
    );
  });

  test('鍙戦€佺┖ JSON 鍜?Bearer锛涘苟鍙戙€佹垚鍔熷悗鍙?service 閲嶅缓鍧囦笉閲嶅鍒涘缓', () async {
    final reply = Completer<ResponseBody>();
    adapter.respond = (_) => reply.future;
    final first = service.requestOnce(scope: session.scope);
    final second = service.requestOnce(scope: session.scope);
    expect(identical(first, second), isTrue);
    reply.complete(authReply({'export': pendingExport()}, 202));
    expect((await first).id, 1);
    await second;
    await NodeLocAccountExportService(transport)
        .requestOnce(scope: session.scope);
    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/me/export');
    expect(jsonDecode(request.data as String), isEmpty);
    expect(request.contentType, Headers.jsonContentType);
    expect(request.headers['authorization'], 'Bearer sampleToken');
    expect(request.followRedirects, isFalse);
  });

  test('浼犺緭澶辫触鍚庝笉鑷姩閲嶅彂缁撴灉涓嶇‘瀹氱殑鍒涘缓璇锋眰', () async {
    adapter.respond = (request) => throw DioException(
      requestOptions: request,
      type: DioExceptionType.receiveTimeout,
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        service.requestOnce(scope: session.scope),
        throwsA(isA<NodeLocTransportException>()),
      );
    }
    expect(adapter.requests, hasLength(1));
  });

  test('鎴愬姛杞借嵎寮傚父銆佹剰澶栨垚鍔熺姸鎬佸強鏈嶅姟绔嫆缁濆潎淇濈暀鍘熺粨鏋滆€屼笉鍐?POST', () async {
    for (final reply in [
      authReply({'export': pendingExport()}, 200),
      authReply({'export': null}, 202),
      ResponseBody.fromString('invalid', 202),
      authReply({
        'error': {'code': 'forbidden'},
      }, 403),
      authReply({
        'error': {'code': 'rate_limited'},
      }, 429),
      authReply({}, 500),
    ]) {
      session.setAccount(userId: 42, bearerToken: 'sampleToken');
      adapter.respond = (_) => reply;
      final before = adapter.requests.length;
      final first = service.requestOnce(scope: session.scope);
      await expectLater(first, throwsA(isA<Exception>()));
      final retry = service.requestOnce(scope: session.scope);
      expect(identical(first, retry), isTrue);
      await expectLater(retry, throwsA(isA<Exception>()));
      expect(adapter.requests.length, before + 1);
    }
  });

  test('鍖垮悕鍜屽け鏁?scope 鍦ㄥ彂閫佸墠鎷掔粷', () {
    final old = session.scope;
    session.setAnonymous();
    for (final scope in [old, session.scope]) {
      expect(
        () => service.requestOnce(scope: scope),
        throwsA(isA<NodeLocStaleSessionException>()),
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('鍒囨崲璐﹀彿鍙栨秷璇锋眰骞舵嫆鏀舵棫璐﹀彿鐨勮繜鍒板搷搴', () async {
    final entered = Completer<void>();
    final reply = Completer<ResponseBody>();
    adapter.respond = (_) {
      entered.complete();
      return reply.future;
    };
    final future = service.requestOnce(scope: session.scope);
    final rejected = expectLater(
      future,
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await entered.future;
    final cancelToken = adapter.requests.single.cancelToken!;
    session.setAccount(userId: 43, bearerToken: 'otherToken');
    expect(cancelToken.isCancelled, isTrue);
    reply.complete(authReply({'export': pendingExport()}, 202));
    await rejected;
  });
}
