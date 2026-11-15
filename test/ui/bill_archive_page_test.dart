import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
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

    expect(find.text('删除这条归档？'), findsOneWidget);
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
    expect(find.text('还没有历史压缩包'), findsOneWidget);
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
}
