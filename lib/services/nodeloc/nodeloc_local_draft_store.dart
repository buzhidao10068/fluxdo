import 'dart:convert';

import 'package:hive_ce/hive.dart';

import '../../storage/app_database.dart';
import '../../utils/time_utils.dart';

typedef NodeLocDraftBoxFactory = Future<Box<Map>> Function();

/// NodeLoc 草稿快照，保留服务端任意 JSON data 与独立 revision。
final class NodeLocLocalDraft {
  const NodeLocLocalDraft({
    required this.key,
    required this.data,
    required this.revision,
    required this.updatedAt,
  });

  final String? key;
  final Map<String, dynamic> data;
  final int revision;
  final DateTime updatedAt;
}

/// 与 Discourse DraftData 隔离的 NodeLoc 本地保底存储。
abstract interface class NodeLocLocalDraftStore {
  Future<NodeLocLocalDraft?> read(String account, String draftKey);
  Future<void> write({
    required String account,
    required String draftKey,
    required String? cloudKey,
    required Map<String, dynamic> data,
    required int revision,
  });
  Future<void> delete(String account, String draftKey);
}

final class HiveNodeLocLocalDraftStore implements NodeLocLocalDraftStore {
  HiveNodeLocLocalDraftStore({
    NodeLocDraftBoxFactory? boxFactory,
    DateTime Function()? now,
  }) : _boxFactory = boxFactory ?? (() => AppDatabase.namedBox(_boxName)),
       _now = now ?? DateTime.now;

  static const _boxName = 'nodeloc_local_drafts';
  static const _dataKey = 'data';
  static const _revisionKey = 'revision';
  static const _updatedAtKey = 'updated_at';

  final NodeLocDraftBoxFactory _boxFactory;
  final DateTime Function() _now;

  @override
  Future<NodeLocLocalDraft?> read(String account, String draftKey) async {
    final box = await _boxFactory();
    final raw = box.get(_entryKey(account, draftKey));
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw[_dataKey] as String);
      if (data is! Map) throw const FormatException('草稿 data 格式无效');
      return NodeLocLocalDraft(
        key: raw['cloud_key'] as String?,
        data: Map<String, dynamic>.from(data),
        revision: (raw[_revisionKey] as num).toInt(),
        updatedAt: TimeUtils.parseUtcTime(raw[_updatedAtKey] as String)!,
      );
    } catch (_) {
      await box.delete(_entryKey(account, draftKey));
      return null;
    }
  }

  @override
  Future<void> write({
    required String account,
    required String draftKey,
    required String? cloudKey,
    required Map<String, dynamic> data,
    required int revision,
  }) async {
    final box = await _boxFactory();
    await box.put(_entryKey(account, draftKey), {
      'cloud_key': cloudKey,
      _dataKey: jsonEncode(data),
      _revisionKey: revision,
      _updatedAtKey: _now().toUtc().toIso8601String(),
    });
  }

  @override
  Future<void> delete(String account, String draftKey) async {
    final box = await _boxFactory();
    await box.delete(_entryKey(account, draftKey));
  }

  String _entryKey(String account, String draftKey) =>
      jsonEncode([account, draftKey]);
}
