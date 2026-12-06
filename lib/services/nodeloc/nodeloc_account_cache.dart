import 'package:hive_ce/hive.dart';

import '../../storage/app_database.dart';
import 'nodeloc_session.dart';

/// 所有受读者权限影响的本地数据都应使用当前范围的 box。
final class NodeLocAccountCache {
  static final _pending = <String, Future<void>>{};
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

  /// 退出后清除捕获的旧范围；旧操作的范围检查阻止再次写入。
  Future<void> clearScope(NodeLocSessionScope scope) async {
    await _serialize(scope.cacheNamespace, () async {
      final box = await _openBox(scope.cacheNamespace);
      await box.clear();
    });
  }

  Future<T> _withBox<T>(
    NodeLocSessionScope? scope,
    Future<T> Function(Box<Map> box) operation,
  ) {
    final captured = scope ?? _session.scope;
    return _serialize(
      captured.cacheNamespace,
      () => _session.runScoped(captured, () async {
        final box = await _openBox(captured.cacheNamespace);
        _session.requireCurrent(captured);
        // 已发起的写入只能落到捕获范围的 box，不会影响其他身份。
        return operation(box);
      }),
    );
  }

  // 同一账号的已开始写入先完成，再清空；清理之后排队的旧写入由范围校验拒绝。
  Future<T> _serialize<T>(String namespace, Future<T> Function() action) {
    final previous = _pending[namespace] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending[namespace] = tail;
    tail.then((_) {
      if (identical(_pending[namespace], tail)) _pending.remove(namespace);
    });
    return result;
  }
}
