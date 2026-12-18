/// 节点审核队列响应。条目字段随服务端协议进一步确认后再做强类型投影。
final class NodeLocNodeReviewQueue {
  const NodeLocNodeReviewQueue({
    required this.counts,
    required this.items,
    required this.kindCounts,
    required this.nextBefore,
    required this.reputationPenaltyMax,
  });

  final Map<String, int> counts;
  final List<Map<String, dynamic>> items;
  final Map<String, int> kindCounts;
  final Object? nextBefore;
  final int reputationPenaltyMax;

  factory NodeLocNodeReviewQueue.fromJson(Object? value) {
    final json = _stringKeyedMap(value);
    if (json == null) {
      throw const FormatException('NodeLoc 节点审核队列响应格式无效');
    }
    final counts = _counts(json['counts'], 'counts');
    for (final name in ['approved', 'ignored', 'pending', 'rejected']) {
      if (!counts.containsKey(name)) {
        throw FormatException('NodeLoc 节点审核队列缺少 $name 计数');
      }
    }
    final kindCounts = _counts(json['kind_counts'], 'kind_counts');
    final rawItems = json['items'];
    final nextBefore = json['next_before'];
    final penalty = json['reputation_penalty_max'];
    if (rawItems is! List ||
        rawItems.any((item) => _stringKeyedMap(item) == null) ||
        (nextBefore != null && nextBefore is! String && nextBefore is! int) ||
        penalty is! int ||
        penalty < 0) {
      throw const FormatException('NodeLoc 节点审核队列字段格式无效');
    }
    return NodeLocNodeReviewQueue(
      counts: Map.unmodifiable(counts),
      items: List.unmodifiable(
        rawItems.cast<Map<String, dynamic>>().map(
          (item) => Map<String, dynamic>.unmodifiable(_stringKeyedMap(item)!),
        ),
      ),
      kindCounts: Map.unmodifiable(kindCounts),
      nextBefore: nextBefore,
      reputationPenaltyMax: penalty,
    );
  }

  static Map<String, int> _counts(Object? value, String field) {
    final map = _stringKeyedMap(value);
    if (map == null ||
        map.entries.any(
          (entry) => entry.value is! int || (entry.value as int) < 0,
        )) {
      throw FormatException('NodeLoc 节点审核队列 $field 格式无效');
    }
    return map.map((key, value) => MapEntry(key, value as int));
  }

  static Map<String, dynamic>? _stringKeyedMap(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) return null;
    return Map<String, dynamic>.from(value);
  }
}
