import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/bill_import.dart';
import 'package:flowledger/application/usecases/import_local_bills.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/bill/memory_bill_inbox.dart';
import 'package:flowledger/infra/bill/zip_bill_unpacker.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ui/pages/import_page.dart';
import 'package:flowledger/ui/pages/bill_export_guide_page.dart';

import 'fake_device_bridge.dart';

final t0 = DateTime(2026, 11, 5, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

({ImportPage page, LedgerSession session, MemoryBillInbox inbox}) buildPage({
  BillPasswords? passwords,
  BillArchive? archive,
  MemoryBillInbox? inbox,
  FakeDeviceBridge? device,
}) {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'test',
  );
  final billInbox = inbox ?? MemoryBillInbox();
  final importer = BillImportUseCase(
    unpacker: const ZipBillUnpacker(),
    inbox: billInbox,
    session: session,
    decode: decodeCsvBytes,
    passwords: passwords,
    archive: archive,
  );
  final localBills = device == null
      ? null
      : ImportLocalBillsUseCase(device: device, importer: importer);
  return (
    page: ImportPage(
      importer: importer,
      now: () => t0,
      archive: archive,
      localBills: localBills,
    ),
    session: session,
    inbox: billInbox,
  );
}

BillPasswords knownPasswords() => BillPasswords(
  store: MemoryBillPasswordStore(),
  clock: FixedClock(),
  initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
    '123456',
  ], at: t0),
);

LocalBillFile pickedBill({
  required String id,
  required String fileName,
  required List<int> bytes,
}) => LocalBillFile(
  id: id,
  fileName: fileName,
  receivedAt: t0,
  bytes: Uint8List.fromList(bytes),
);

void main() {
  testWidgets('从文件管理器选择本地账单后直接导入', (tester) async {
    final device = FakeDeviceBridge();
    final bytes = File('test/fixtures/wechat_sample.csv').readAsBytesSync();
    device.pickedBillFile = LocalBillFile(
      id: 'picked-1',
      fileName: '微信支付账单(20261001-20261031).csv',
      receivedAt: t0,
      bytes: Uint8List.fromList(bytes),
    );
    final built = buildPage(device: device);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(find.text('本地账单'), findsOneWidget);
    expect(find.text('从文件中选择'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    expect(device.pickBillFileCount, 1);
    final bills = await built.inbox.list();
    expect(bills, hasLength(1));
    expect(bills.single.state, BillInboxState.parsed);
    expect(built.session.view.txnsOf(), isNotEmpty);
    expect(find.textContaining('导入 1 份'), findsOneWidget);
  });

  testWidgets('本地账单下面的卡片可以打开微信与支付宝导出步骤', (tester) async {
    final built = buildPage(device: FakeDeviceBridge());

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('open-wechat-guide')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-alipay-guide')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('open-wechat-guide')));
    await tester.pumpAndSettle();
    expect(find.text('微信导出账单'), findsOneWidget);
    expect(
      find.text(BillExportGuidePage.wechatSteps.first.title),
      findsOneWidget,
    );

    Navigator.of(tester.element(find.text('微信导出账单'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('open-alipay-guide')));
    await tester.pumpAndSettle();
    expect(find.text('支付宝导出账单'), findsOneWidget);
    expect(
      find.text(BillExportGuidePage.alipaySteps.first.title),
      findsOneWidget,
    );
  });

  testWidgets('选择加密压缩包时直接弹出解压密码输入框', (tester) async {
    final device = FakeDeviceBridge();
    device.pickedBillFile = pickedBill(
      id: 'picked-zip',
      fileName: '微信支付账单(20261001-20261031).zip',
      bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
    );
    final built = buildPage(device: device);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    expect(find.text('微信账单解压密码'), findsOneWidget);
  });

  testWidgets('关掉解压密码弹窗后，压缩包留在导入历史顶部可以重试', (tester) async {
    final device = FakeDeviceBridge();
    device.pickedBillFile = pickedBill(
      id: 'picked-zip',
      fileName: '微信支付账单(20261001-20261031).zip',
      bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final built = buildPage(device: device, archive: archive);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('导入历史'), findsOneWidget);
    final billName = find.text('微信支付账单(20261001-20261031).zip');
    await tester.scrollUntilVisible(
      billName,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(billName, findsOneWidget);
    expect(find.text('解析'), findsOneWidget);

    await tester.ensureVisible(find.text('解析'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();
    expect(find.text('微信账单解压密码'), findsOneWidget);
  });

  testWidgets('密码桶里的码在导入时自动试解，不再要求用户输入', (tester) async {
    final device = FakeDeviceBridge();
    device.pickedBillFile = pickedBill(
      id: 'picked-zip',
      fileName: '微信支付账单(20261001-20261031).zip',
      bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
    );
    final built = buildPage(device: device, passwords: knownPasswords());

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    expect(find.text('微信账单解压密码'), findsNothing);
    expect(find.text('解析'), findsNothing);
    // 解析成功的账单不再留在待处理列表里。
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsNothing);
  });

  testWidgets('解析成功的账单列在「导入历史」卡片里', (tester) async {
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final device = FakeDeviceBridge();
    device.pickedBillFile = pickedBill(
      id: 'picked-csv',
      fileName: '微信支付账单(20261001-20261031).csv',
      bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    );
    final built = buildPage(device: device, archive: archive);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    // 标题在卡片外面，「未处理的账单」那一层没有了，归档记录直接列在卡里。
    expect(find.text('未处理的账单'), findsNothing);
    expect(find.text('查看导入历史'), findsNothing);
    expect(find.text('导入历史'), findsOneWidget);
    expect(find.text('导出教程'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('微信支付账单(20261001-20261031).csv'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('新增 4 笔 · 合并 0 笔'), findsOneWidget);
  });

  testWidgets('没有导入记录时导入历史给空态说明', (tester) async {
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final built = buildPage(archive: archive);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('这里记录每次账单导入的结果'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('导入历史'), findsOneWidget);
  });

  testWidgets('解析后压缩包与解压码一起归档，导入历史里直接能看到', (tester) async {
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final device = FakeDeviceBridge();
    device.pickedBillFile = pickedBill(
      id: 'picked-zip',
      fileName: '微信支付账单(20261001-20261031).zip',
      bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
    );
    final built = buildPage(
      device: device,
      passwords: knownPasswords(),
      archive: archive,
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    // 导入时已经用密码桶里的码试解开，直接归档。
    expect(archive.entries, hasLength(1));
    expect(archive.entries.single.password, '123456');

    await tester.scrollUntilVisible(
      find.text('微信支付账单(20261001-20261031).zip'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsOneWidget);
    expect(find.textContaining('解压码 123456'), findsOneWidget);
  });
}
