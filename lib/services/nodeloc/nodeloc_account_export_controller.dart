import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_account_export.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_account_export_service.dart';
import 'nodeloc_session.dart';

/// 账号导出页面状态。创建失败也保留结果，避免对结果未知的 POST 自动重试。
final class NodeLocAccountExportController extends ChangeNotifier {
  final NodeLocAccountExportService service;
  final NodeLocSessionScope scope;
  NodeLocAccountExport? export;
  Object? error;
  bool busy = false;
  bool downloading = false;
  int received = 0;
  int total = 0;
  Future<NodeLocAccountExport>? _createAttempt;
  CancelToken? _token;
  bool _disposed = false;

  NodeLocAccountExportController._(this.service, this.scope) {
    service.session.addListener(_sessionChanged);
  }

  factory NodeLocAccountExportController.create(
    NodeLocAccountExportService service,
  ) => NodeLocAccountExportController._(service, service.scope);

  bool get invalidated => !service.session.isCurrent(scope);

  void _sessionChanged() {
    if (invalidated) {
      _token?.cancel();
      export = null;
      error = null;
      busy = false;
      downloading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    if (invalidated || busy || _createAttempt != null) return;
    busy = true;
    error = null;
    _token = CancelToken();
    notifyListeners();
    try {
      export = await service.read(scope: scope, cancelToken: _token);
    } catch (value) {
      if (!invalidated) {
        if (value is NodeLocApiException && value.statusCode == 404) {
          export = null;
        } else {
          error = value;
        }
      }
    } finally {
      busy = false;
      _token = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> request() async {
    if (invalidated || busy) return;
    final attempt = _createAttempt ??= service.requestOnce(scope: scope);
    busy = true;
    error = null;
    notifyListeners();
    try {
      export = await attempt;
    } catch (value) {
      if (!invalidated) error = value;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<String?> download() async {
    final current = export;
    if (invalidated || busy || current == null || current.status != 'ready') {
      return null;
    }
    downloading = true;
    received = 0;
    total = current.sizeBytes ?? 0;
    error = null;
    _token = CancelToken();
    notifyListeners();
    try {
      return await service.download(
        export: current,
        scope: scope,
        cancelToken: _token!,
        onProgress: (value, length) {
          if (invalidated || _disposed) return;
          received = value;
          if (length > 0) total = length;
          notifyListeners();
        },
      );
    } catch (value) {
      if (!invalidated) error = value;
      return null;
    } finally {
      downloading = false;
      _token = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    service.session.removeListener(_sessionChanged);
    _token?.cancel();
    super.dispose();
  }
}
