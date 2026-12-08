import 'dart:convert';

import 'nodeloc_auth.dart';

enum NodeLocProfileField {
  name('name', 'name', 50),
  bio('bio_raw', 'bio', 3000),
  website('website', 'website', 300),
  location('location', 'location', 100);

  const NodeLocProfileField(this.readKey, this.writeKey, this.limit);
  final String readKey;
  final String writeKey;
  final int limit;

  NodeLocProfileValidation? validate(String value) {
    final length = this == website
        ? utf8.encode(value).length
        : value.runes.length;
    if (length > limit) return NodeLocProfileValidation.tooLong;
    if (this == website && value.isNotEmpty) {
      final uri = Uri.tryParse(value);
      if (uri == null ||
          !(value.startsWith('https://') || value.startsWith('http://')) ||
          uri.host.isEmpty ||
          value.contains(RegExp(r'\s'))) {
        return NodeLocProfileValidation.invalidUrl;
      }
    }
    return null;
  }
}

enum NodeLocProfileValidation { tooLong, invalidUrl }

enum NodeLocProfileEditKind { keep, clear, set }

/// 保留、清空与设值分开表示，不能从响应中缺失的字段推导清空操作。
final class NodeLocProfileEdit {
  const NodeLocProfileEdit.keep()
    : kind = NodeLocProfileEditKind.keep,
      value = null;
  const NodeLocProfileEdit.clear()
    : kind = NodeLocProfileEditKind.clear,
      value = '';
  const NodeLocProfileEdit.set(String this.value)
    : kind = NodeLocProfileEditKind.set;

  final NodeLocProfileEditKind kind;
  final String? value;
}

final class NodeLocProfileMissingFieldException implements Exception {
  const NodeLocProfileMissingFieldException(this.field);
  final NodeLocProfileField field;
}

final class NodeLocMeProfile {
  NodeLocMeProfile._(
    this.id,
    this.username,
    Map<NodeLocProfileField, String?> values,
  ) : _values = Map.unmodifiable(values);

  final int id;
  final String username;
  final Map<NodeLocProfileField, String?> _values;

  factory NodeLocMeProfile.fromJson(Map<String, dynamic> json) {
    final user = NodeLocAuthUser.fromJson(json);
    final values = <NodeLocProfileField, String?>{};
    for (final field in NodeLocProfileField.values) {
      if (!json.containsKey(field.readKey)) continue;
      final value = json[field.readKey];
      // 显式 null 保留存在性，但不能自动推导为空字符串参与写入。
      if (value == null) {
        values[field] = null;
        continue;
      }
      if (value is! String) throw const FormatException('NodeLoc 本人资料字段格式无效');
      values[field] = value;
    }
    return NodeLocMeProfile._(user.id, user.username, values);
  }

  bool contains(NodeLocProfileField field) => _values.containsKey(field);
  String? value(NodeLocProfileField field) => _values[field];

  Map<String, String> merge(
    Map<NodeLocProfileField, NodeLocProfileEdit> edits,
  ) {
    final result = <String, String>{};
    for (final field in NodeLocProfileField.values) {
      final edit = edits[field] ?? const NodeLocProfileEdit.keep();
      if (edit.kind == NodeLocProfileEditKind.keep) {
        final retained = value(field);
        if (retained == null) throw NodeLocProfileMissingFieldException(field);
        result[field.writeKey] = retained;
      } else {
        result[field.writeKey] = edit.value!;
      }
    }
    return result;
  }
}
