import 'package:dio/dio.dart';

import '../../models/nodeloc_group.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocGroupsService {
  const NodeLocGroupsService(this._transport);
  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  String _path(String name) {
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name');
    return 'groups/${Uri.encodeComponent(name)}';
  }

  Future<List<NodeLocGroup>> list({
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async => NodeLocGroup.listFromJson(
    await _transport.requestJson(
      'GET',
      'groups',
      scope: scope,
      cancelToken: cancelToken,
    ),
  );

  Future<NodeLocGroup> detail(
    String name, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async => NodeLocGroup.detailFromJson(
    await _transport.requestJson(
      'GET',
      _path(name),
      scope: scope,
      cancelToken: cancelToken,
    ),
  );

  Future<NodeLocGroupMembersPage> members(
    String name, {
    int page = 1,
    String? query,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    return NodeLocGroupMembersPage.fromJson(
      await _transport.requestJson(
        'GET',
        '${_path(name)}/members',
        queryParameters: {
          'page': page,
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        },
        scope: scope,
        cancelToken: cancelToken,
      ),
    );
  }
}
