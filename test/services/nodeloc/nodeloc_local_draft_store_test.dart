import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_local_draft_store.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;
  late Box<Map> box;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nodeloc_drafts_');
    box = await Hive.openBox<Map>('nodeloc_draft_test', path: tempDir.path);
  });

  tearDown(() async {
    if (box.isOpen) await box.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('完整保留任意嵌套 NodeLoc JSON 并按账号隔离 revision/key', () async {
    final store = HiveNodeLocLocalDraftStore(boxFactory: () async => box);
    final data = <String, dynamic>{
      'title': '示例',
      'tags': '测试,活动',
      'game': {
        'prizes': [
          {'name': '一等奖', 'quantity': 1},
        ],
      },
      'future_field': [null, true, 3.5],
    };
    await store.write(
      account: 'site-user-a',
      draftKey: 'create-topic:vps',
      cloudKey: 'new_topic:abc',
      data: data,
      revision: 6,
    );

    final saved = await store.read('site-user-a', 'create-topic:vps');
    expect(saved?.key, 'new_topic:abc');
    expect(saved?.revision, 6);
    expect(saved?.data, data);
    expect(await store.read('site-user-b', 'create-topic:vps'), isNull);
  });
}
