import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'nodeloc_api_exception.dart';

/// 仅负责 NodeLoc API v1 的 HTTP 与 JSON 协议，不包含站点状态或分页策略。
///
/// 此客户端不复用 Discourse 的 Dio 实例：NodeLoc 原生请求不应带 Linux.do
/// Cookie、CSRF 或 Cloudflare 业务拦截器，也不能自动重放非幂等请求。
class NodeLocApiTransport {
  NodeLocApiTransport({
    required String apiBaseUrl,
    required String acceptLanguage,
    HttpClientAdapter? adapter,
  }) : _baseUri = _parseBaseUri(apiBaseUrl),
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
  }

  final Uri _baseUri;
  final Dio _dio;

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
  }) async => _send(
    method,
    path,
    queryParameters: queryParameters,
    data: body == null ? null : jsonEncode(body),
    headers: headers,
    contentType: body == null ? null : Headers.jsonContentType,
    cancelToken: cancelToken,
    connectTimeout: connectTimeout,
    sendTimeout: sendTimeout,
    receiveTimeout: receiveTimeout,
    onSendProgress: onSendProgress,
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
  }) => _send(
    method,
    path,
    queryParameters: queryParameters,
    data: formData,
    headers: headers,
    cancelToken: cancelToken,
    connectTimeout: connectTimeout,
    sendTimeout: sendTimeout,
    receiveTimeout: receiveTimeout,
    onSendProgress: onSendProgress,
  );

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? data,
    Map<String, dynamic>? headers,
    String? contentType,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    void Function(int sent, int total)? onSendProgress,
  }) async {
    final uri = _resolveEndpoint(path);
    final Response<String> response;
    try {
      response = await _dio.request<String>(
        uri.toString(),
        data: data,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        options: Options(
          method: method,
          headers: headers,
          contentType: contentType,
          connectTimeout: connectTimeout,
          sendTimeout: sendTimeout,
          receiveTimeout: receiveTimeout,
        ),
      );
    } on DioException catch (error) {
      throw NodeLocTransportException(error);
    }
    final statusCode = response.statusCode!;
    if (statusCode == 204) return null;
    if (statusCode < 200 || statusCode >= 300) {
      throw _apiException(response, statusCode);
    }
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

  static Uri _parseBaseUri(String apiBaseUrl) {
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path != '/api/v1' && uri.path != '/api/v1/')) {
      throw ArgumentError.value(
        apiBaseUrl,
        'apiBaseUrl',
        '必须是 /api/v1 的 HTTP(S) 基址',
      );
    }
    return uri.replace(path: '/api/v1/');
  }

  Uri _resolveEndpoint(String path) {
    final endpoint = Uri.parse(path.startsWith('/') ? path.substring(1) : path);
    if (endpoint.hasScheme ||
        endpoint.hasAuthority ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.path.startsWith('/') ||
        endpoint.pathSegments.contains('..')) {
      throw ArgumentError.value(path, 'path', '必须是 API 相对路径，查询参数需单独传入');
    }
    return _baseUri.resolveUri(endpoint);
  }

  void close({bool force = false}) => _dio.close(force: force);
}
