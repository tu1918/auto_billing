import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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

  test('新增 / 合并明细随归档落盘，旧记录没有明细也能读', () async {
    final directory = await Directory.systemTemp.createTemp('bill_archive');
    addTearDown(() => directory.delete(recursive: true));

    final archive = BillArchive(
      store: FileBillArchiveStore(directory: directory),
    );
    await archive.load();
    await archive.add(
      BillArchiveEntry(
        id: 'a',
        fileName: '微信支付账单.zip',
        source: BillSource.wechatCsv,
        parsedAt: DateTime(2026, 11, 5),
        newTxns: 1,
        merged: 1,
        newItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 3, 12, 30),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '瑞幸咖啡',
            description: '拿铁',
            txnId: 'txn:raw:a:1',
          ),
        ],
        mergedItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 2, 8, 5),
            amountCents: 300,
            direction: Direction.inflow,
            counterparty: '地铁',
            description: '',
            txnId: 'txn:raw:a:2',
            keptSources: const {TxnSource.page},
            keptTitle: '地铁出行',
          ),
        ],
      ),
    );
    await archive.add(entry('b', parsedAt: DateTime(2026, 11, 1)));

    final reopened = BillArchive(
      store: FileBillArchiveStore(directory: directory),
    );
    await reopened.load();
    final loaded = reopened.entries.firstWhere((item) => item.id == 'a');
    expect(loaded.newItems.single.title, '瑞幸咖啡');
    expect(loaded.newItems.single.amountCents, 1200);
    expect(loaded.newItems.single.txnId, 'txn:raw:a:1');
    expect(loaded.mergedItems.single.amountCents, 300);
    expect(loaded.mergedItems.single.direction, Direction.inflow);
    expect(loaded.mergedItems.single.txnId, 'txn:raw:a:2');
    expect(loaded.mergedItems.single.keptSources, {TxnSource.page});
    expect(loaded.mergedItems.single.keptTitle, '地铁出行');

    final old = reopened.entries.firstWhere((item) => item.id == 'b');
    expect(old.newTxns, 3);
    expect(old.merged, 1);
    expect(old.newItems, isEmpty);
    expect(old.mergedItems, isEmpty);
  });
}
