import 'dart:collection';

/// NodeLoc 草稿的任意 JSON 数据和服务端同步元信息。
///
/// `data` 不映射到 Discourse 的 DraftData，避免丢弃 NodeLoc 新增字段。
final class NodeLocDraft {
  NodeLocDraft({
    required this.key,
    required Map<String, dynamic> data,
    required this.updatedAt,
    required this.revision,
    required this.device,
    this.publishAt,
    this.conflict,
    this.expiresAt,
  }) : data = _freezeMap(data);

  final String key;
  final Map<String, dynamic> data;
  final String? updatedAt;
  final int revision;
  final String? device;
  final Object? publishAt;
  final Object? conflict;
  final String? expiresAt;

  factory NodeLocDraft.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    if (json['key'] is! String || rawData is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 草稿缺少 key 或 data');
    }
    final revision = json['revision'];
    if (revision is! int) {
      throw const FormatException('NodeLoc 草稿 revision 格式无效');
    }
    return NodeLocDraft(
      key: json['key'] as String,
      data: rawData,
      updatedAt: json['updated_at'] as String?,
      revision: revision,
      device: json['device'] as String?,
      publishAt: _copyJsonValue(json['publish_at']),
      conflict: _copyJsonValue(json['conflict']),
      expiresAt: json['expires_at'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'data': _thawMap(data),
    'updated_at': updatedAt,
    'revision': revision,
    'device': device,
    'publish_at': _thawValue(publishAt),
    'conflict': _thawValue(conflict),
    'expires_at': expiresAt,
  };
}

final class NodeLocDraftList {
  NodeLocDraftList({
    required List<NodeLocDraft> drafts,
    required this.lifetimeDays,
    required this.limit,
    required this.warnDays,
  }) : drafts = List.unmodifiable(drafts);

  final List<NodeLocDraft> drafts;
  final int? lifetimeDays;
  final int? limit;
  final int? warnDays;

  factory NodeLocDraftList.fromJson(Map<String, dynamic> json) {
    final values = json['drafts'];
    if (values is! List) {
      throw const FormatException('NodeLoc 草稿列表缺少 drafts');
    }
    return NodeLocDraftList(
      drafts: values
          .map((value) {
            if (value is! Map<String, dynamic>) {
              throw const FormatException('NodeLoc 草稿列表项格式无效');
            }
            return NodeLocDraft.fromJson(value);
          })
          .toList(growable: false),
      lifetimeDays: _optionalInt(json['lifetime_days']),
      limit: _optionalInt(json['limit']),
      warnDays: _optionalInt(json['warn_days']),
    );
  }
}

final class NodeLocDraftSaveReceipt {
  const NodeLocDraftSaveReceipt({
    required this.revision,
    required this.updatedAt,
  });

  final int revision;
  final String? updatedAt;

  factory NodeLocDraftSaveReceipt.fromJson(Map<String, dynamic> json) {
    if (json['revision'] is! int) {
      throw const FormatException('NodeLoc 草稿保存回执缺少 revision');
    }
    return NodeLocDraftSaveReceipt(
      revision: json['revision'] as int,
      updatedAt: json['updated_at'] as String?,
    );
  }
}

Map<String, dynamic> _freezeMap(Map<String, dynamic> value) =>
    UnmodifiableMapView({
      for (final entry in value.entries) entry.key: _copyJsonValue(entry.value),
    });

Map<String, dynamic> _thawMap(Map<String, dynamic> value) => {
  for (final entry in value.entries) entry.key: _thawValue(entry.value),
};

Object? _copyJsonValue(Object? value) {
  if (value is Map<String, dynamic>) return _freezeMap(value);
  if (value is List) return List.unmodifiable(value.map(_copyJsonValue));
  return value;
}

Object? _thawValue(Object? value) {
  if (value is Map<String, dynamic>) return _thawMap(value);
  if (value is List) return value.map(_thawValue).toList(growable: false);
  return value;
}

int? _optionalInt(Object? value) => value is int ? value : null;
