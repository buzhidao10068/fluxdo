import 'package:hive_ce/hive.dart';

import '../../storage/app_database.dart';
import 'nodeloc_session.dart';

/// 所有受读者权限影响的本地数据都应使用当前范围的 box。
final class NodeLocAccountCache {
  NodeLocAccountCache(
    this._session, {
    Future<Box<Map>> Function(String name)? openBox,
  }) : _openBox = openBox ?? AppDatabase.namedBox;

  final NodeLocSession _session;
  final Future<Box<Map>> Function(String name) _openBox;

  Future<Object?> read(String key, {NodeLocSessionScope? scope}) =>
      _withBox(scope, (box) async => box.get(key)?['value']);

  Future<void> write(String key, Object? value, {NodeLocSessionScope? scope}) =>
      _withBox(scope, (box) => box.put(key, {'value': value}));

  Future<void> remove(String key, {NodeLocSessionScope? scope}) =>
      _withBox(scope, (box) => box.delete(key));

  Future<T> _withBox<T>(
    NodeLocSessionScope? scope,
    Future<T> Function(Box<Map> box) operation,
  ) {
    final captured = scope ?? _session.scope;
    return _session.runScoped(captured, () async {
      final box = await _openBox(captured.cacheNamespace);
      _session.requireCurrent(captured);
      // 已发起的写入只能落到捕获范围的 box，不会影响其他身份。
      return operation(box);
    });
  }
}
