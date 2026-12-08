import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_me_profile.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_me_service.dart';
import 'nodeloc_session.dart';

/// 回读结果与结果不确定的写请求不一致，需要用户核对草稿。
final class NodeLocProfileReadbackMismatchException implements Exception {
  const NodeLocProfileReadbackMismatchException();
}

final class NodeLocMeController extends ChangeNotifier {
  NodeLocMeController({required this.service, required this.session})
    : _scope = session.scope {
    if (!identical(service.session, session)) {
      throw ArgumentError('本人资料服务会话不匹配');
    }
    session.addListener(_sessionChanged);
  }

  final NodeLocMeService service;
  final NodeLocSession session;
  final NodeLocSessionScope _scope;
  final _edits = <NodeLocProfileField, NodeLocProfileEdit>{};
  final _fieldErrors = <NodeLocProfileField, Object>{};
  NodeLocMeProfile? _profile;
  Object? _error;
  bool _busy = false;
  bool _readbackPending = false;
  Map<String, String>? _uncertainPayload;
  bool _disposed = false;
  CancelToken? _cancelToken;
  DateTime? _retryAt;
  Timer? _retryTimer;

  NodeLocMeProfile? get profile => _profile;
  Object? get error => _error;
  bool get busy => _busy;
  bool get dirty => _edits.isNotEmpty;
  bool get readbackPending => _readbackPending;
  bool get writeUncertain => _uncertainPayload != null;
  bool get invalidated => _scope.userId == null || !session.isCurrent(_scope);
  bool get canRetry => _retryAt == null || !DateTime.now().isBefore(_retryAt!);
  Map<NodeLocProfileField, Object> get fieldErrors =>
      Map.unmodifiable(_fieldErrors);

  String value(NodeLocProfileField field) =>
      _edits[field]?.value ?? _profile?.value(field) ?? '';

  void setValue(NodeLocProfileField field, String value) {
    if (_busy || invalidated || _readbackPending || _profile == null) return;
    if (_profile!.contains(field) && _profile!.value(field) == value) {
      _edits.remove(field);
    } else {
      _edits[field] = value.isEmpty
          ? const NodeLocProfileEdit.clear()
          : NodeLocProfileEdit.set(value);
    }
    _fieldErrors.remove(field);
    _error = null;
    notifyListeners();
  }

  bool _begin() {
    if (_disposed || _busy || invalidated || !canRetry) return false;
    _busy = true;
    _error = null;
    _fieldErrors.clear();
    _cancelToken = CancelToken();
    notifyListeners();
    return true;
  }

  void _accept(NodeLocMeProfile profile) {
    session.requireCurrent(_scope);
    _profile = profile;
    _edits.clear();
    _readbackPending = false;
    _uncertainPayload = null;
  }

  void _failed(Object failure) {
    if (_disposed || invalidated) return;
    _error = failure;
    if (failure is NodeLocProfileWriteAcceptedException) {
      _readbackPending = true;
    }
    if (failure is NodeLocApiException) {
      if (failure.statusCode == 429) {
        final wait = failure.retryAfter ?? const Duration(seconds: 30);
        _retryAt = DateTime.now().add(wait);
        _retryTimer?.cancel();
        _retryTimer = Timer(wait, () {
          if (!_disposed) notifyListeners();
        });
      }
      for (final field in NodeLocProfileField.values) {
        final reason = failure.fields[field.writeKey];
        if (reason is String) _fieldErrors[field] = reason;
        if (reason is List) {
          _fieldErrors[field] = reason.whereType<String>().join('\n');
        }
      }
    }
  }

  void _finish() {
    if (_disposed) return;
    _busy = false;
    _cancelToken = null;
    notifyListeners();
  }

  Future<bool> load() async {
    if (_readbackPending || dirty || !_begin()) return false;
    try {
      final result = await service.get(
        scope: _scope,
        cancelToken: _cancelToken,
      );
      if (_disposed || invalidated) return false;
      _accept(result);
      return true;
    } catch (failure) {
      _failed(failure);
      return false;
    } finally {
      _finish();
    }
  }

  Future<bool> save() async {
    if (_profile == null || !dirty || _readbackPending || !_begin()) {
      return false;
    }
    try {
      for (final entry in _edits.entries) {
        final validation = entry.key.validate(entry.value.value!);
        if (validation != null) _fieldErrors[entry.key] = validation;
      }
      if (_fieldErrors.isNotEmpty) return false;
      final latest = await service.get(
        scope: _scope,
        cancelToken: _cancelToken,
      );
      if (_disposed || invalidated) return false;
      final payload = latest.merge(_edits);
      try {
        await service.put(payload, scope: _scope, cancelToken: _cancelToken);
      } on NodeLocTransportException {
        // 未收到响应不能证明写入失败；只有 PUT 阶段需要先回读核对。
        if (!_disposed && !invalidated) {
          _uncertainPayload = payload;
          _readbackPending = true;
        }
        rethrow;
      }
      if (_disposed || invalidated) return false;
      // PUT 只返回基础资料。回读失败时锁定输入，只允许重试 GET。
      _readbackPending = true;
      final result = await service.get(
        scope: _scope,
        cancelToken: _cancelToken,
      );
      if (_disposed || invalidated) return false;
      _accept(result);
      return true;
    } catch (failure) {
      _failed(failure);
      return false;
    } finally {
      _finish();
    }
  }

  Future<bool> retryReadback() async {
    if (!_readbackPending || !_begin()) return false;
    try {
      final result = await service.get(
        scope: _scope,
        cancelToken: _cancelToken,
      );
      if (_disposed || invalidated) return false;
      final expected = _uncertainPayload;
      if (expected != null) {
        // 缺失或 null 不能当成不匹配后解锁写入。
        final actual = result.merge({});
        if (expected.entries.any((entry) => actual[entry.key] != entry.value)) {
          _profile = result;
          _edits.removeWhere(
            (field, edit) => result.value(field) == edit.value,
          );
          _uncertainPayload = null;
          _readbackPending = false;
          _error = const NodeLocProfileReadbackMismatchException();
          return false;
        }
      }
      _accept(result);
      return true;
    } catch (failure) {
      _failed(failure);
      return false;
    } finally {
      _finish();
    }
  }

  void _sessionChanged() {
    if (!invalidated) return;
    _cancelToken?.cancel();
    _retryTimer?.cancel();
    _profile = null;
    _edits.clear();
    _fieldErrors.clear();
    _error = null;
    _retryAt = null;
    _readbackPending = false;
    _uncertainPayload = null;
    _busy = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_sessionChanged);
    _cancelToken?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }
}
