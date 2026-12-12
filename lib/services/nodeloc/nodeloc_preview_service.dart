import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocPreviewService {
  const NodeLocPreviewService(this._transport);

  final NodeLocApiTransport _transport;

  Future<String> preview({
    required String raw,
    NodeLocSessionScope? scope,
  }) async {
    final session = _transport.session;
    if (session == null) throw StateError('预览需要登录');
    final capturedScope = scope ?? session.scope;
    if (capturedScope.userId == null) throw StateError('预览需要登录');
    session.requireCurrent(capturedScope);

    final response = await _transport.requestJson(
      'POST',
      'preview',
      scope: capturedScope,
      body: {'raw': raw},
    );
    session.requireCurrent(capturedScope);
    if (response is! Map<String, dynamic> || response['html'] is! String) {
      throw NodeLocProtocolException(
        statusCode: 200,
        body: response?.toString(),
        cause: const FormatException('预览响应缺少 html'),
      );
    }
    return response['html'] as String;
  }
}
