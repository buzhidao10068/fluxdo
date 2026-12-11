import '../utils/time_utils.dart';

/// 账号归档任务。保留服务端状态原文，不把未知状态推断为可下载。
final class NodeLocAccountExport {
  const NodeLocAccountExport._({
    required this.id,
    required this.status,
    required this.createdAt,
    required this.readyAt,
    required this.expiresAt,
    required this.sizeBytes,
    required this.downloadUrl,
  });

  final int id;
  final String status;
  final DateTime createdAt;
  final DateTime? readyAt;
  final DateTime? expiresAt;
  final int? sizeBytes;
  final String? downloadUrl;

  bool get isPending => status == 'pending';

  factory NodeLocAccountExport.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 导出任务对象无效');
    }
    final id = value['id'];
    final status = value['status'];
    final sizeBytes = value['size_bytes'];
    final downloadUrl = value['download_url'];
    if (id is! int || id <= 0 || status is! String || status.trim().isEmpty) {
      throw const FormatException('NodeLoc 导出任务标识或状态无效');
    }
    if (sizeBytes != null && (sizeBytes is! int || sizeBytes < 0)) {
      throw const FormatException('NodeLoc 导出任务大小无效');
    }
    if (downloadUrl != null && downloadUrl is! String) {
      throw const FormatException('NodeLoc 导出下载地址无效');
    }
    return NodeLocAccountExport._(
      id: id,
      status: status,
      createdAt: _time(value, 'created_at', nullable: false)!,
      readyAt: _time(value, 'ready_at', nullable: true),
      expiresAt: _time(value, 'expires_at', nullable: true),
      sizeBytes: sizeBytes as int?,
      downloadUrl: downloadUrl as String?,
    );
  }
}

DateTime? _time(
  Map<String, dynamic> value,
  String key, {
  required bool nullable,
}) {
  final raw = value[key];
  if (value.containsKey(key) && raw == null && nullable) return null;
  if (raw is String) {
    final parsed = TimeUtils.parseUtcTime(raw);
    if (parsed != null) return parsed;
  }
  throw FormatException('NodeLoc 导出任务时间 $key 无效');
}
