import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'nodeloc_api_exception.dart';
import 'nodeloc_session.dart';
import 'nodeloc_site_config.dart';
import '../download_service.dart';

/// 仅负责 NodeLoc API v1 的 HTTP 与 JSON 协议，不包含站点状态或分页策略。
///
/// 此客户端不复用 Discourse 的 Dio 实例：NodeLoc 原生请求不应带 Linux.do
/// Cookie、CSRF 或 Cloudflare 业务拦截器，也不能自动重放非幂等请求。
class NodeLocApiTransport {
  NodeLocApiTransport({
    required String acceptLanguage,
    String? apiBaseUrl,
    NodeLocSession? session,
    HttpClientAdapter? adapter,
    this.onUnauthorized,
  }) : _session = session,
       _site = _siteFor(apiBaseUrl, session),
       _dio = Dio(
         BaseOptions(
           connectTimeout: const Duration(seconds: 30),
           sendTimeout: const Duration(seconds: 30),
           receiveTimeout: const Duration(seconds: 30),
           headers: {
             Headers.acceptHeader: Headers.jsonContentType,
             HttpHeaders.acceptLanguageHeader: acceptLanguage,
           },
           responseType: ResponseType.plain,
           followRedirects: false,
           // 接受所有 HTTP 状态，统一在下方解码响应。
           validateStatus: (status) => status != null,
         ),
       ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          try {
            final scope = options.extra[_scopeExtraKey] as NodeLocSessionScope?;
            if (!_site.isApiUri(options.uri)) {
              throw ArgumentError('最终请求 URI 不在配置的 NodeLoc API 下');
            }
            if (options.headers.keys.any(_isRestrictedHeader)) {
              throw ArgumentError('调用方不能设置凭据或 Host 请求头');
            }
            final authorization = scope == null
                ? null
                : _session!.apiAuthorization(options.uri, scope);
            if (authorization != null) {
              options.headers[HttpHeaders.authorizationHeader] = authorization;
            }
            handler.next(options);
          } catch (error, stackTrace) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: error,
                stackTrace: stackTrace,
              ),
            );
          }
        },
      ),
    );
  }

  static const _scopeExtraKey = 'nodeloc.session.scope';

  final NodeLocSession? _session;
  final NodeLocSiteConfig _site;
  final Dio _dio;
  final void Function(NodeLocSessionScope scope)? onUnauthorized;

  NodeLocSession? get session => _session;
  NodeLocSiteConfig get site => _site;

  static NodeLocSiteConfig _siteFor(
    String? apiBaseUrl,
    NodeLocSession? session,
  ) {
    if (session != null && apiBaseUrl == null) return session.site;
    if (session == null && apiBaseUrl != null) {
      return NodeLocSiteConfig.fromApiBaseUrl(apiBaseUrl);
    }
    throw ArgumentError('必须恰好提供 apiBaseUrl 或 session');
  }

  /// 执行 JSON 请求。成功的 204 返回 null，其他成功状态要求 JSON。
  Future<Object?> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? body,
    Map<String, dynamic>? headers,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    void Function(int sent, int total)? onSendProgress,
    NodeLocSessionScope? scope,
    int? expectedStatus,
  }) async => _send(
    method,
    path,
    queryParameters: queryParameters,
    data: body == null ? null : jsonEncode(body),
    headers: headers,
    scope: scope,
    contentType: body == null ? null : Headers.jsonContentType,
    cancelToken: cancelToken,
    connectTimeout: connectTimeout,
    sendTimeout: sendTimeout,
    receiveTimeout: receiveTimeout,
    onSendProgress: onSendProgress,
    expectedStatus: expectedStatus,
  );

  /// 上传 multipart 表单，支持取消、时限和上传进度。
  Future<Object?> uploadMultipart(
    String method,
    String path, {
    required FormData formData,
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? headers,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    void Function(int sent, int total)? onSendProgress,
    NodeLocSessionScope? scope,
    int? expectedStatus,
  }) => _send(
    method,
    path,
    queryParameters: queryParameters,
    data: formData,
    headers: headers,
    scope: scope,
    cancelToken: cancelToken,
    connectTimeout: connectTimeout,
    sendTimeout: sendTimeout,
    receiveTimeout: receiveTimeout,
    onSendProgress: onSendProgress,
    expectedStatus: expectedStatus,
  );

  /// SSE 仍使用同一受限客户端，不允许重定向或向其他 origin 发送令牌。
  /// 调用方取消或身份变化时关闭连接；心跳超时由上层安排退避重连。
  Stream<List<int>> eventStream(
    String path, {
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
  }) async* {
    final session = _session;
    if (session == null) throw ArgumentError('SSE 需要会话');
    session.requireCurrent(scope);
    final connection = CancelToken();
    void changed() {
      if (!session.isCurrent(scope)) connection.cancel();
    }

    session.addListener(changed);
    unawaited(cancelToken.whenCancel.then((_) => connection.cancel()));
    if (cancelToken.isCancelled) connection.cancel();
    try {
      final response = await _dio.get<ResponseBody>(
        _site.resolveEndpoint(path).toString(),
        cancelToken: connection,
        options: Options(
          responseType: ResponseType.stream,
          headers: {Headers.acceptHeader: 'text/event-stream'},
          extra: {_scopeExtraKey: scope},
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      session.requireCurrent(scope);
      final status = response.statusCode!;
      if (status != 200) {
        if (status == 401 && scope.userId != null) {
          onUnauthorized?.call(scope);
        }
        throw NodeLocApiException(
          statusCode: status,
          error: null,
          retryAfter: _parseRetryAfter(
            response.headers[HttpHeaders.retryAfterHeader]?.firstOrNull,
          ),
          requestId: response.headers['x-request-id']?.firstOrNull,
          responseBody: null,
        );
      }
      final contentType = response.headers.value(Headers.contentTypeHeader);
      if (contentType?.split(';').first.trim().toLowerCase() !=
          'text/event-stream') {
        throw const NodeLocProtocolException(
          statusCode: 200,
          body: null,
          cause: FormatException('SSE 响应必须是 text/event-stream'),
        );
      }
      await for (final bytes in response.data!.stream.timeout(
        const Duration(seconds: 60),
      )) {
        session.requireCurrent(scope);
        if (connection.isCancelled) return;
        yield bytes;
      }
    } on DioException catch (error) {
      // 主动关闭流是正常结束，不能把取消异常传给已解除的订阅。
      if (connection.isCancelled || !session.isCurrent(scope)) return;
      session.requireCurrent(scope);
      throw NodeLocTransportException(error);
    } on NodeLocStaleSessionException {
      return;
    } finally {
      session.removeListener(changed);
      connection.cancel();
    }
  }

  /// 通过已登录的 NodeLoc 会话流式保存账号 ZIP，不把响应载入内存或交给
  /// Discourse 下载客户端。只允许任务自身的固定下载路由，且不跟随重定向。
  Future<String> downloadAccountExport({
    required int exportId,
    required String downloadUrl,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    final session = _session;
    if (session == null) throw ArgumentError('账号导出下载需要账号会话');
    session.requireCurrent(scope);
    if (exportId <= 0 || scope.userId == null) {
      throw ArgumentError('账号导出标识无效');
    }
    final expectedPath = '/api/v1/me/export/$exportId/download';
    final uri = Uri.tryParse(downloadUrl);
    final resolvedUri = uri == null ? null : _site.apiOrigin.resolveUri(uri);
    if (uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path != expectedPath ||
        resolvedUri == null ||
        !_site.isApiUri(resolvedUri)) {
      throw ArgumentError('账号导出下载地址不符合接口契约');
    }

    final connection = CancelToken();
    void changed() {
      if (!session.isCurrent(scope)) connection.cancel();
    }

    session.addListener(changed);
    unawaited(cancelToken.whenCancel.then((_) => connection.cancel()));
    if (cancelToken.isCancelled) connection.cancel();
    DownloadReservation? reservation;
    try {
      final response = await _dio.get<ResponseBody>(
        resolvedUri.toString(),
        cancelToken: connection,
        onReceiveProgress: (received, total) {
          if (session.isCurrent(scope)) onProgress(received, total);
        },
        options: Options(
          responseType: ResponseType.stream,
          headers: {Headers.acceptHeader: 'application/zip'},
          extra: {_scopeExtraKey: scope},
          followRedirects: false,
          receiveTimeout: const Duration(minutes: 30),
        ),
      );
      session.requireCurrent(scope);
      final status = response.statusCode ?? 0;
      if (status != 200) {
        if (status == 401) onUnauthorized?.call(scope);
        throw NodeLocApiException(
          statusCode: status,
          error: null,
          retryAfter: _parseRetryAfter(
            response.headers[HttpHeaders.retryAfterHeader]?.firstOrNull,
          ),
          requestId: response.headers['x-request-id']?.firstOrNull,
          responseBody: null,
        );
      }
      if (response.headers
              .value(Headers.contentTypeHeader)
              ?.split(';')
              .first
              .trim()
              .toLowerCase() !=
          'application/zip') {
        throw const NodeLocProtocolException(
          statusCode: 200,
          body: null,
          cause: FormatException('账号导出必须返回 application/zip'),
        );
      }
      final disposition = response.headers.value('content-disposition');
      final name = DownloadService.sanitizeFileName(
        disposition == null
            ? null
            : DownloadService.parseContentDisposition(disposition),
      );
      if (name == null || !name.toLowerCase().endsWith('.zip')) {
        throw const NodeLocProtocolException(
          statusCode: 200,
          body: null,
          cause: FormatException('账号导出文件名无效'),
        );
      }
      final directory = await DownloadService.resolveDownloadDirectory();
      session.requireCurrent(scope);
      reservation = DownloadService.reserveAvailableDownload(
        directory: directory,
        fileName: name,
      );
      final file = File(reservation.temporaryPath);
      final sink = file.openWrite();
      try {
        await for (final chunk in response.data!.stream) {
          session.requireCurrent(scope);
          if (connection.isCancelled) {
            throw DioException(
              requestOptions: response.requestOptions,
              type: DioExceptionType.cancel,
            );
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      session.requireCurrent(scope);
      await reservation.commit();
      return reservation.savePath;
    } on DioException catch (error) {
      await reservation?.release();
      if (!session.isCurrent(scope)) throw const NodeLocStaleSessionException();
      if (error.error is NodeLocStaleSessionException) {
        throw error.error! as NodeLocStaleSessionException;
      }
      if (CancelToken.isCancel(error) && !cancelToken.isCancelled) {
        throw const NodeLocStaleSessionException();
      }
      throw NodeLocTransportException(error);
    } catch (_) {
      await reservation?.release();
      rethrow;
    } finally {
      session.removeListener(changed);
      connection.cancel();
    }
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? data,
    Map<String, dynamic>? headers,
    NodeLocSessionScope? scope,
    String? contentType,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    void Function(int sent, int total)? onSendProgress,
    int? expectedStatus,
  }) async {
    if (scope != null && _session == null) {
      throw ArgumentError('旧 transport 不接受 NodeLoc 会话范围');
    }
    final activeSession = _session;
    final capturedScope = activeSession == null
        ? null
        : (scope ?? activeSession.scope);
    if (capturedScope != null) activeSession!.requireCurrent(capturedScope);
    final uri = _site.resolveEndpoint(path);
    final suppliedHeaders = headers ?? const <String, dynamic>{};
    if (suppliedHeaders.keys.any(_isRestrictedHeader)) {
      throw ArgumentError('调用方不能设置凭据或 Host 请求头');
    }
    final Response<String> response;
    try {
      response = await _dio.request<String>(
        uri.toString(),
        data: data,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress == null || capturedScope == null
            ? onSendProgress
            : (sent, total) {
                if (activeSession!.isCurrent(capturedScope)) {
                  onSendProgress(sent, total);
                }
              },
        options: Options(
          method: method,
          headers: Map<String, dynamic>.of(suppliedHeaders),
          extra: {_scopeExtraKey: ?capturedScope},
          contentType: contentType,
          connectTimeout: connectTimeout,
          sendTimeout: sendTimeout,
          receiveTimeout: receiveTimeout,
        ),
      );
    } on DioException catch (error) {
      if (capturedScope != null && !_session!.isCurrent(capturedScope)) {
        throw const NodeLocStaleSessionException();
      }
      if (error.error is NodeLocStaleSessionException) {
        throw error.error! as NodeLocStaleSessionException;
      }
      throw NodeLocTransportException(error);
    }
    if (capturedScope != null) _session!.requireCurrent(capturedScope);
    final statusCode = response.statusCode!;
    if (statusCode < 200 || statusCode >= 300) {
      if (statusCode == 401 &&
          capturedScope?.userId != null &&
          !uri.path.startsWith('/api/v1/auth/')) {
        onUnauthorized?.call(capturedScope!);
      }
      throw _apiException(response, statusCode);
    }
    if (expectedStatus != null && statusCode != expectedStatus) {
      throw NodeLocProtocolException(
        statusCode: statusCode,
        body: response.data,
        cause: const FormatException('响应状态不符合端点契约'),
      );
    }
    if (statusCode == 204) return null;
    try {
      return jsonDecode(response.data ?? '');
    } on FormatException catch (error) {
      throw NodeLocProtocolException(
        statusCode: statusCode,
        body: response.data,
        cause: error,
      );
    }
  }

  NodeLocApiException _apiException(
    Response<String> response,
    int statusCode,
  ) => NodeLocApiException(
    statusCode: statusCode,
    error: _parseErrorBody(response.data),
    retryAfter: _parseRetryAfter(
      response.headers[HttpHeaders.retryAfterHeader]?.firstOrNull,
    ),
    requestId: response.headers['x-request-id']?.firstOrNull,
    responseBody: response.data,
  );

  NodeLocApiError? _parseErrorBody(String? body) {
    if (body == null || body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
      return error is Map<String, dynamic>
          ? NodeLocApiError.fromJson(error)
          : null;
    } on FormatException {
      return null;
    }
  }

  Duration? _parseRetryAfter(String? header) {
    if (header == null) return null;
    final value = header.trim();
    if (RegExp(r'^\d+$').hasMatch(value)) {
      final seconds = int.tryParse(value);
      if (seconds == null) return null;
      final delay = Duration(seconds: seconds);
      // 超出 Duration 可表示的范围时不要把溢出值交给调用方。
      if (delay.inSeconds != seconds) {
        return null;
      }
      return delay;
    }
    try {
      final delay = HttpDate.parse(value).difference(DateTime.now());
      return delay.isNegative ? Duration.zero : delay;
    } on HttpException {
      return null;
    }
  }

  static bool _isRestrictedHeader(String name) {
    final normalized = name.toLowerCase();
    return normalized == HttpHeaders.authorizationHeader ||
        normalized == HttpHeaders.cookieHeader ||
        normalized == HttpHeaders.hostHeader;
  }

  void close({bool force = false}) => _dio.close(force: force);
}
