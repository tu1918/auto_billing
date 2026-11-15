import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/page_extensions.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/page_extensions.dart';
import 'package:flowledger/ui/widgets/page_extension_card.dart';

import 'fake_device_bridge.dart';

final class _Clock implements Clock {
  @override
  DateTime now() => DateTime(2026, 11, 13, 12);
}

final class _Ids implements IdGen {
  int _next = 0;
  @override
  String newId() => 'test-${_next++}';
}

final class _Repository implements PageExtensionRepository {
  _Repository(this.catalog);

  PageExtensionCatalog catalog;
  PageExtensionImport? nextImport;
  int imports = 0;
  final confirmations = <bool>[];

  @override
  Future<PageExtensionCatalog> load() async => catalog;

  @override
  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  }) async {
    imports++;
    confirmations.add(confirmDuplicate);
    return nextImport ?? PageExtensionImport(catalog: catalog);
  }

  @override
  Future<PageExtensionImport> updateImported(String source, String text) async =>
      nextImport ?? PageExtensionImport(catalog: catalog);

  @override
  Future<PageExtensionCatalog> deleteImported(String source) async => catalog;

  @override
  Future<PageExtensionCatalog> setBuiltinEnabled(
    String id,
    bool enabled,
  ) async => catalog;
}

PageExtension builtinTransfer() => PageExtension.fromJsonString(
  File('assets/pages/alipay_transfer.json').readAsStringSync(),
);

final class _SilentDiagnostics implements Diagnostics {
  const _SilentDiagnostics();

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/none');
}

void main() {
  testWidgets('页面适配卡列出规则，导入失败与成功都有反馈', (tester) async {
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: [builtinTransfer()],
        errors: const ['demo.json：未知字段'],
        revision: 1,
      ),
    );
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
    );
    await service.load();

    final device = FakeDeviceBridge();
    var changed = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: device,
            onChanged: () => changed++,
          ),
        ),
      ),
    );

    expect(find.text('页面适配'), findsOneWidget);
    expect(find.text('1 份'), findsOneWidget);
    expect(find.textContaining('alipay.transfer'), findsNothing);

    await tester.tap(find.text('页面适配'));
    await tester.pumpAndSettle();

    expect(find.textContaining('alipay.transfer'), findsOneWidget);
    expect(find.textContaining('未知字段'), findsOneWidget);

    device.pickedJson = '{"schema":1}';
    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      error: '缺少字符串字段 id',
    );
    await tester.tap(find.text('导入适配文件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('缺少字符串字段 id'), findsOneWidget);
    expect(changed, 0);

    // 等上一条 SnackBar 退场，避免挡住导入按钮。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      id: 'demo.cashier',
    );
    await tester.tap(find.text('导入适配文件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已导入 demo.cashier'), findsOneWidget);
    expect(changed, 1);
  });

  testWidgets('导入处理同一页面的文件前先确认，取消则不写盘', (tester) async {
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: [builtinTransfer()],
        errors: const [],
        revision: 1,
      ),
    );
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
    );
    await service.load();

    final device = FakeDeviceBridge()..pickedJson = '{"schema":1}';
    var changed = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: device,
            onChanged: () => changed++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('页面适配'));
    await tester.pumpAndSettle();

    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      id: 'demo.other',
      duplicates: const ['示例收银台（demo.cashier）'],
    );

    await tester.tap(find.text('导入适配文件'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('适配规则重复'), findsOneWidget);
    expect(find.textContaining('demo.cashier'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.imports, 1);
    expect(repository.confirmations, [false]);
    expect(changed, 0);

    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      id: 'demo.other',
      duplicates: const ['示例收银台（demo.cashier）'],
    );
    await tester.tap(find.text('导入适配文件'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('适配规则重复'), findsOneWidget);
    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      id: 'demo.other',
    );
    await tester.tap(find.text('仍然导入'));
    await tester.pumpAndSettle();

    expect(repository.imports, 3);
    expect(repository.confirmations, [false, false, true]);
    expect(find.textContaining('已导入 demo.other'), findsOneWidget);
    expect(changed, 1);
  });
}
