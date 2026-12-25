import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/ui/ledger_reveal.dart';
import 'package:flowledger/ui/pages/bill_archive_page.dart';

final t0 = DateTime(2026, 11, 15, 21);

BillArchiveEntry entry(String id, String fileName, {String? password}) =>
    BillArchiveEntry(
      id: id,
      fileName: fileName,
      source: BillSource.wechatCsv,
      password: password,
      parsedAt: t0,
      newTxns: 4,
      merged: 1,
    );

Future<BillArchive> archiveWith(List<BillArchiveEntry> entries) async {
  final archive = BillArchive(store: MemoryBillArchiveStore());
  await archive.load();
  for (final item in entries) {
    await archive.add(item);
  }
  return archive;
}

Widget host(BillArchive archive) =>
    MaterialApp(home: BillArchivePage(archive: archive));

void main() {
  testWidgets('列出文件名、解压码与解析结果', (tester) async {
    final archive = await archiveWith([
      entry('a', '微信支付账单.zip', password: '123456'),
      entry('b', '支付宝账单.csv'),
      entry('c', '旧微信账单.zip'),
    ]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    expect(find.text('微信支付账单.zip'), findsOneWidget);
    expect(find.textContaining('解压码 123456'), findsOneWidget);
    expect(find.text('支付宝账单.csv'), findsOneWidget);
    expect(find.textContaining('无需解压码'), findsOneWidget);
    expect(find.textContaining('解压码未记录'), findsOneWidget);
    expect(find.textContaining('新增 4 笔 · 合并 1 笔'), findsNWidgets(3));
  });

  testWidgets('单条删除只移除这条记录', (tester) async {
    final archive = await archiveWith([
      entry('a', '微信支付账单.zip', password: '123456'),
      entry('b', '支付宝账单.csv'),
    ]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(find.text('删除这条导入记录？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(archive.entries, hasLength(1));
    expect(find.text('微信支付账单.zip'), findsNothing);
    expect(find.text('支付宝账单.csv'), findsOneWidget);
  });

  testWidgets('清空后回到空态', (tester) async {
    final archive = await archiveWith([
      entry('a', '微信支付账单.zip', password: '123456'),
      entry('b', '支付宝账单.csv'),
    ]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();

    expect(archive.entries, isEmpty);
    expect(find.text('这里记录每次账单导入的结果'), findsOneWidget);
  });

  testWidgets('点击记录展开新增明细，合并明细默认收起', (tester) async {
    final archive = await archiveWith([
      BillArchiveEntry(
        id: 'a',
        fileName: '微信支付账单.zip',
        source: BillSource.wechatCsv,
        parsedAt: t0,
        newTxns: 1,
        merged: 1,
        newItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 3, 12, 30),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '瑞幸咖啡',
            description: '拿铁',
          ),
        ],
        mergedItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 2, 8, 5),
            amountCents: 300,
            direction: Direction.outflow,
            counterparty: '地铁',
            description: '乘车码',
          ),
        ],
      ),
    ]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    // 未点击时明细完全收起。
    expect(find.text('瑞幸咖啡'), findsNothing);
    expect(find.text('地铁'), findsNothing);

    await tester.tap(find.text('微信支付账单.zip'));
    await tester.pumpAndSettle();

    expect(find.text('新增 1 笔'), findsOneWidget);
    expect(find.text('瑞幸咖啡'), findsOneWidget);
    // 合并部分仍然收起。
    expect(find.text('合并 1 笔'), findsOneWidget);
    expect(find.text('地铁'), findsNothing);

    await tester.tap(find.text('合并 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('地铁'), findsOneWidget);

    await tester.tap(find.text('合并 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('地铁'), findsNothing);
  });

  testWidgets('旧记录没有明细时说明只保留了笔数', (tester) async {
    final archive = await archiveWith([entry('a', '微信支付账单.zip')]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    await tester.tap(find.text('微信支付账单.zip'));
    await tester.pumpAndSettle();

    expect(find.textContaining('只保留了笔数'), findsOneWidget);

    await tester.tap(find.text('合并 1 笔'));
    await tester.pumpAndSettle();
    expect(find.textContaining('只保留了笔数'), findsNWidgets(2));
  });

  testWidgets('没有归档时清空按钮不可用', (tester) async {
    final archive = await archiveWith([]);

    await tester.pumpWidget(host(archive));
    await tester.pumpAndSettle();

    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });

  testWidgets('去对账把本批新增流水带回上一页，合并行说明保留的是哪一条', (tester) async {
    final archive = await archiveWith([
      BillArchiveEntry(
        id: 'a',
        fileName: '微信支付账单.zip',
        source: BillSource.wechatCsv,
        parsedAt: t0,
        newTxns: 2,
        merged: 1,
        newItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 3, 12, 30),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '瑞幸咖啡',
            description: '拿铁',
            txnId: 'txn:raw:x:1',
          ),
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 3, 18, 5),
            amountCents: 3500,
            direction: Direction.outflow,
            counterparty: '超市',
            description: '水果',
            txnId: 'txn:raw:x:2',
          ),
        ],
        mergedItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 2, 8, 5),
            amountCents: 300,
            direction: Direction.outflow,
            counterparty: '地铁',
            description: '乘车码',
            txnId: 'txn:raw:x:3',
            keptSources: const {TxnSource.page},
            keptTitle: '地铁出行',
          ),
        ],
      ),
    ]);

    LedgerReveal? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<LedgerReveal>(
                    MaterialPageRoute<LedgerReveal>(
                      builder: (_) => BillArchivePage(archive: archive),
                    ),
                  );
                },
                child: const Text('打开导入历史'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开导入历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('微信支付账单.zip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('合并 1 笔'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已存在：地铁出行（支付页面记账）'), findsOneWidget);

    await tester.tap(find.text('去流水页对账 2 笔'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.txnIds, {'txn:raw:x:1', 'txn:raw:x:2'});
    expect(find.text('导入历史'), findsNothing);
  });

  testWidgets('单条明细可以只定位自己', (tester) async {
    final archive = await archiveWith([
      BillArchiveEntry(
        id: 'a',
        fileName: '微信支付账单.zip',
        source: BillSource.wechatCsv,
        parsedAt: t0,
        newTxns: 1,
        merged: 1,
        newItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 3, 12, 30),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '瑞幸咖啡',
            description: '拿铁',
            txnId: 'txn:raw:x:1',
          ),
        ],
        mergedItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 2, 8, 5),
            amountCents: 300,
            direction: Direction.outflow,
            counterparty: '地铁',
            description: '乘车码',
            txnId: 'txn:raw:x:3',
          ),
        ],
      ),
    ]);

    LedgerReveal? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<LedgerReveal>(
                    MaterialPageRoute<LedgerReveal>(
                      builder: (_) => BillArchivePage(archive: archive),
                    ),
                  );
                },
                child: const Text('打开导入历史'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开导入历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('微信支付账单.zip'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('在流水页定位').first);
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.txnIds, {'txn:raw:x:1'});
  });
}
