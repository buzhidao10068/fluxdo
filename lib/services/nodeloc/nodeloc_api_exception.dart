/// NodeLoc API 的标准错误对象。
class NodeLocApiError {
  const NodeLocApiError({
    this.code,
    this.message,
    this.fields = const {},
    this.details = const {},
  });

  final String? code;
  final String? message;
  final Map<String, dynamic> fields;

  /// 除标准字段外保留服务端错误对象中的字段，避免丢失端点特有信息。
  final Map<String, dynamic> details;

  factory NodeLocApiError.fromJson(Map<String, dynamic> json) {
    final fieldsValue = json['fields'];
    return NodeLocApiError(
      code: json['code'] is String ? json['code'] as String : null,
      message: json['message'] is String ? json['message'] as String : null,
      fields: fieldsValue is Map<String, dynamic>
          ? Map.unmodifiable(fieldsValue)
          : const {},
      details: Map.unmodifiable(
        Map<String, dynamic>.of(json)
          ..remove('code')
          ..remove('message')
          ..remove('fields'),
      ),
    );
  }
}

/// NodeLoc 服务端返回非 2xx 状态时抛出的 HTTP 业务响应异常。
class NodeLocApiException implements Exception {
  const NodeLocApiException({
    required this.statusCode,
    required this.error,
    required this.retryAfter,
    required this.requestId,
    required this.responseBody,
  });

  final int statusCode;
  final NodeLocApiError? error;

  /// 服务端建议的等待时间，由调用方用于提示或决定何时再次发起请求。
  final Duration? retryAfter;
  final String? requestId;

  /// 原始响应体供非标准错误响应诊断使用。
  final String? responseBody;

  String? get code => error?.code;
  String? get message => error?.message;
  Map<String, dynamic> get fields => error?.fields ?? const {};

  bool get isMerged => statusCode == 404 && code == 'merged';

  NodeLocMergedTarget? get mergedTarget {
    if (!isMerged) return null;
    final target = error?.details['merged_into'];
    if (target is! Map<String, dynamic>) return null;
    final topicId = target['topic_id'];
    if (topicId is! int || topicId <= 0) return null;
    final postNumber = target['post_number'];
    return NodeLocMergedTarget(
      topicId: topicId,
      postNumber: postNumber is int && postNumber > 0 ? postNumber : null,
    );
  }

  @override
  String toString() => 'NodeLocApiException(HTTP $statusCode)';
}

final class NodeLocMergedTarget {
  const NodeLocMergedTarget({required this.topicId, this.postNumber});

  final int topicId;
  final int? postNumber;
}

/// 请求未得到 NodeLoc HTTP 响应时抛出的传输异常。
///
/// [cause] 保留 Dio 的连接、超时、TLS 等底层异常；它与
/// [NodeLocApiException] 的服务端业务响应区分。
class NodeLocTransportException implements Exception {
  const NodeLocTransportException(this.cause);

  final Object cause;

  @override
  String toString() => 'NodeLocTransportException';
}

/// 收到 HTTP 响应但其成功载荷无法解码时抛出的协议异常。
class NodeLocProtocolException implements Exception {
  const NodeLocProtocolException({
    required this.statusCode,
    required this.body,
    required this.cause,
  });

  final int statusCode;
  final String? body;
  final FormatException cause;

  @override
  String toString() => 'NodeLocProtocolException(HTTP $statusCode)';
}
