/// NodeLoc 站点提供的帖子举报原因。
final class NodeLocReportReason {
  const NodeLocReportReason({
    required this.reason,
    required this.label,
    this.requiresNote = false,
    this.reportable = false,
  });

  final String reason;
  final String label;
  final bool requiresNote;
  final bool reportable;

  factory NodeLocReportReason.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 举报原因格式无效');
    }
    // NodeLoc 用 key 作为提交值，用 value/label 提供当前语言的显示文案。
    final reason = json['key'] ?? json['reason'];
    if (reason is! String || reason.trim().isEmpty) {
      throw const FormatException('NodeLoc 举报原因标识无效');
    }
    String? display;
    for (final key in ['value', 'label', 'name', 'title', 'description']) {
      final value = json[key];
      if (value is String && value.trim().isNotEmpty) {
        display = value.trim();
        break;
      }
    }
    final requiresNote = json['requires_note'];
    if (requiresNote != null && requiresNote is! bool) {
      throw const FormatException('NodeLoc 举报备注要求格式无效');
    }
    final reportable = json['report'];
    if (reportable != null && reportable is! bool) {
      throw const FormatException('NodeLoc 举报权限格式无效');
    }
    final other = json['other'];
    if (other != null && other is! bool) {
      throw const FormatException('NodeLoc 其他原因标记格式无效');
    }
    return NodeLocReportReason(
      reason: reason.trim(),
      label: display ?? reason.trim(),
      requiresNote: requiresNote == true || other == true,
      reportable: reportable == true,
    );
  }

  static List<NodeLocReportReason> listFromJson(Object? json) {
    final values = switch (json) {
      {'reasons': final List<dynamic> reasons} => reasons,
      final List<dynamic> reasons => reasons,
      _ => throw const FormatException('NodeLoc 举报原因列表格式无效'),
    };
    if (values.isEmpty) {
      throw const FormatException('NodeLoc 举报原因列表不能为空');
    }
    final seen = <String>{};
    final result = <NodeLocReportReason>[];
    for (final value in values) {
      final reason = NodeLocReportReason.fromJson(value);
      if (!seen.add(reason.reason)) {
        throw const FormatException('NodeLoc 举报原因不能重复');
      }
      if (reason.reportable) result.add(reason);
    }
    if (result.isEmpty) {
      throw const FormatException('NodeLoc 没有可用的举报原因');
    }
    return List.unmodifiable(result);
  }
}
