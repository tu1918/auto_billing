import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';

final t0 = DateTime(2026, 11, 15, 21);

BillArchiveEntry entry(
  String id, {
  String fileName = '微信支付账单.zip',
  String? password = '123456',
  DateTime? parsedAt,
}) => BillArchiveEntry(
  id: id,
  fileName: fileName,
  source: BillSource.wechatCsv,
  password: password,
  parsedAt: parsedAt ?? t0,
  newTxns: 3,
  merged: 1,
);

void main() {
  test('归档按解析时间倒序，同 id 覆盖', () async {
    final store = MemoryBillArchiveStore();
    final archive = BillArchive(store: store);
    await archive.load();

    await archive.add(entry('a', parsedAt: DateTime(2026, 11, 1)));
    await archive.add(entry('b', parsedAt: DateTime(2026, 11, 3)));
    await archive.add(
      entry('a', parsedAt: DateTime(2026, 11, 5), password: '778899'),
    );

    expect([for (final item in archive.entries) item.id], ['a', 'b']);
    expect(archive.entries.first.password, '778899');
  });

  test('单条删除与清空会落盘', () async {
    final store = MemoryBillArchiveStore();
    final archive = BillArchive(store: store);
    await archive.load();
    await archive.add(entry('a'));
    await archive.add(entry('b'));

    await archive.remove('a');
    expect([for (final item in archive.entries) item.id], ['b']);

    final reopened = BillArchive(store: store);
    await reopened.load();
    expect([for (final item in reopened.entries) item.id], ['b']);

    await reopened.clear();
    expect(reopened.entries, isEmpty);
    expect(store.entries, isEmpty);
  });

  test('文件归档落盘后可重开，坏文件读成空归档', () async {
    final directory = await Directory.systemTemp.createTemp('bill_archive');
    addTearDown(() => directory.delete(recursive: true));

    final archive = BillArchive(
      store: FileBillArchiveStore(directory: directory),
    );
    await archive.load();
    await archive.add(entry('a', password: null));

    final reopened = BillArchive(
      store: FileBillArchiveStore(directory: directory),
    );
    await reopened.load();
    expect(reopened.entries, hasLength(1));
    expect(reopened.entries.single.password, isNull);
    expect(reopened.entries.single.source, BillSource.wechatCsv);

    await File('${directory.path}${Platform.pathSeparator}bill_archives.json')
        .writeAsString('{not json');
    final broken = BillArchive(
      store: FileBillArchiveStore(directory: directory),
    );
    await broken.load();
    expect(broken.entries, isEmpty);
  });
}
