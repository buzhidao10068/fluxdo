import '../../models/nodeloc_draft.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

enum NodeLocDraftConflictChoice { held, current }

/// NodeLoc 个人云草稿 API。
///
/// 云端 revision 仅用于此 API，不与本地自动保存 sequence 混用。
final class NodeLocDraftsService {
  const NodeLocDraftsService(this._transport);

  final NodeLocApiTransport _transport;

  Future<NodeLocDraftList> list({NodeLocSessionScope? scope}) async {
    final captured = _requireScope(scope);
    final response = await _transport.requestJson(
      'GET',
      'drafts',
      scope: captured,
    );
    _requireCurrent(captured);
    return NodeLocDraftList.fromJson(_asMap(response, '草稿列表'));
  }

  Future<NodeLocDraft> get(String key, {NodeLocSessionScope? scope}) async {
    final captured = _requireScope(scope);
    final response = await _transport.requestJson(
      'GET',
      _draftPath(key),
      scope: captured,
    );
    _requireCurrent(captured);
    final wrapper = _asMap(response, '草稿详情');
    return NodeLocDraft.fromJson(_asMap(wrapper['draft'], '草稿详情 draft'));
  }

  Future<NodeLocDraftSaveReceipt> save(
    String key,
    Map<String, dynamic> data, {
    required String device,
    required int revision,
    bool force = false,
    NodeLocSessionScope? scope,
  }) async {
    final captured = _requireScope(scope);
    final response = await _transport.requestJson(
      'PUT',
      _draftPath(key),
      scope: captured,
      body: {
        'data': data,
        'device': device,
        'revision': revision,
        'force': force,
      },
    );
    _requireCurrent(captured);
    return NodeLocDraftSaveReceipt.fromJson(_asMap(response, '草稿保存回执'));
  }

  Future<void> delete(String key, {NodeLocSessionScope? scope}) async {
    final captured = _requireScope(scope);
    await _transport.requestJson(
      'DELETE',
      _draftPath(key),
      scope: captured,
      expectedStatus: 204,
    );
    _requireCurrent(captured);
  }

  Future<NodeLocDraftSaveReceipt> resolveConflict(
    String key,
    NodeLocDraftConflictChoice choice, {
    NodeLocSessionScope? scope,
  }) async {
    final captured = _requireScope(scope);
    final response = await _transport.requestJson(
      'POST',
      '${_draftPath(key)}/conflict',
      scope: captured,
      body: {'use': choice.name},
    );
    _requireCurrent(captured);
    return NodeLocDraftSaveReceipt.fromJson(_asMap(response, '冲突处理回执'));
  }

  NodeLocSessionScope _requireScope(NodeLocSessionScope? scope) {
    final session = _transport.session;
    if (session == null) throw StateError('草稿操作需要登录会话');
    final captured = scope ?? session.scope;
    if (captured.userId == null) throw StateError('草稿操作需要登录');
    session.requireCurrent(captured);
    return captured;
  }

  void _requireCurrent(NodeLocSessionScope scope) =>
      _transport.session!.requireCurrent(scope);

  String _draftPath(String key) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key', '不能为空');
    // encodeComponent 保证斜杠、百分号、问号和井号留在同一个路径段内。
    return 'drafts/${Uri.encodeComponent(key)}';
  }

  Map<String, dynamic> _asMap(Object? value, String label) {
    if (value is Map<String, dynamic>) return value;
    throw NodeLocProtocolException(
      statusCode: 200,
      body: value?.toString(),
      cause: FormatException('NodeLoc $label 响应格式无效'),
    );
  }
}
