import 'dart:convert';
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
  PageExtensionCatalog? nextCatalog;
  PageExtensionImport? nextImport;
  int imports = 0;
  final confirmations = <bool>[];
  final updates = <({String source, String text})>[];
  final deleted = <String>[];
  final toggles = <({String id, bool enabled})>[];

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
  Future<PageExtensionImport> updateImported(String source, String text) async {
    updates.add((source: source, text: text));
    return nextImport ?? PageExtensionImport(catalog: catalog);
  }

  @override
  Future<PageExtensionCatalog> deleteImported(String source) async {
    deleted.add(source);
    return nextCatalog ?? catalog;
  }

  @override
  Future<PageExtensionCatalog> setBuiltinEnabled(
    String id,
    bool enabled,
  ) async {
    toggles.add((id: id, enabled: enabled));
    return nextCatalog ?? catalog;
  }
}

PageExtension builtinTransfer() => PageExtension.fromJsonString(
  File('assets/pages/alipay_transfer.json').readAsStringSync(),
);

PageExtensionEntry _builtinEntry({bool enabled = true, bool active = true}) {
  final extension = builtinTransfer();
  return PageExtensionEntry(
    source: 'assets/pages/alipay_transfer.json',
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: enabled,
    active: active,
    extension: extension,
  );
}

PageExtensionEntry _importedEntry({bool active = true}) {
  final extension = builtinTransfer();
  return PageExtensionEntry(
    source: '/tmp/demo.json',
    origin: PageExtensionOrigin.imported,
    label: '示例导入规则',
    text: jsonEncode(extension.toJson()),
    active: active,
    extension: extension,
  );
}

PageExtensionCatalog _catalog({
  List<PageExtension>? extensions,
  List<PageExtensionEntry> entries = const [],
  List<String> errors = const [],
}) => PageExtensionCatalog(
  extensions: extensions ?? [builtinTransfer()],
  entries: entries,
  errors: errors,
  revision: 1,
);

final class _SilentDiagnostics implements Diagnostics {
  const _SilentDiagnostics();

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/none');
}

Future<PageExtensionService> _serviceFor(
  _Repository repository,
  ValueChanged<List<PageExtension>> onInjected,
) async {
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
    onExtensionsChanged: (extensions) async {
      onInjected([...extensions]);
    },
  );
  await service.load();
  return service;
}

Future<void> _openManage(WidgetTester tester) async {
  await tester.tap(find.text('页面适配'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('管理'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('列表只显示规则名，右下角进入管理', (tester) async {
    final repository = _Repository(
      _catalog(
        entries: [_builtinEntry()],
        errors: const ['导入的适配文件 1：不是有效的 JSON'],
      ),
    );
    final service = await _serviceFor(repository, (_) {});
    final device = FakeDeviceBridge();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(service: service, device: device),
        ),
      ),
    );

    expect(find.text('页面适配'), findsOneWidget);
    expect(find.text('1 份'), findsOneWidget);
    expect(find.textContaining('alipay.transfer'), findsNothing);

    await tester.tap(find.text('页面适配'));
    await tester.pumpAndSettle();

    expect(find.text('支付宝转账成功页'), findsOneWidget);
    expect(find.textContaining('alipay.transfer'), findsNothing);
    expect(find.text('管理'), findsOneWidget);
    expect(find.textContaining('不是有效的 JSON'), findsOneWidget);

    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();

    expect(find.text('页面适配管理'), findsOneWidget);
    expect(find.text('内置页面'), findsOneWidget);
    expect(find.text('导入的页面'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.text('导入适配文件'), findsOneWidget);
  });

  testWidgets('内置开关保存后显示重启按钮', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final device = FakeDeviceBridge();
    repository.nextCatalog = _catalog(
      extensions: const [],
      entries: [_builtinEntry(enabled: false, active: false)],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(service: service, device: device),
        ),
      ),
    );
    await _openManage(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(repository.toggles.single, (id: 'alipay.transfer', enabled: false));
    expect(find.text('已停用 · 重启后生效'), findsOneWidget);
    expect(find.text('重启应用'), findsOneWidget);

    await tester.tap(find.text('重启应用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重启'));
    await tester.pumpAndSettle();
    expect(device.restartCount, 1);
  });

  testWidgets('导入文件可编辑并保存，校验通过后出现重启按钮', (tester) async {
    final repository = _Repository(
      _catalog(entries: [_builtinEntry(), _importedEntry()]),
    );
    final service = await _serviceFor(repository, (_) {});
    final device = FakeDeviceBridge();
    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      requiresRestart: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(service: service, device: device),
        ),
      ),
    );
    await _openManage(tester);

    expect(find.text('示例导入规则'), findsOneWidget);
    expect(find.byTooltip('编辑'), findsOneWidget);
    expect(find.byTooltip('删除'), findsOneWidget);

    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('编辑「示例导入规则」'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(repository.updates.single.source, '/tmp/demo.json');
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('导入文件删除后错误消失并出现重启按钮', (tester) async {
    final repository = _Repository(
      _catalog(
        entries: [
          _builtinEntry(),
          const PageExtensionEntry(
            source: '/tmp/duplicate.json',
            origin: PageExtensionOrigin.imported,
            label: '导入的适配文件 2',
            text: '{}',
            enabled: false,
            error: '与内置规则使用同一个 id，未启用',
          ),
        ],
      ),
    );
    final service = await _serviceFor(repository, (_) {});
    final device = FakeDeviceBridge();
    repository.nextCatalog = _catalog(entries: [_builtinEntry()]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(service: service, device: device),
        ),
      ),
    );
    await _openManage(tester);

    expect(find.textContaining('与内置规则使用同一个 id'), findsOneWidget);
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(repository.deleted.single, '/tmp/duplicate.json');
    expect(find.textContaining('与内置规则使用同一个 id'), findsNothing);
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('管理页导入成功后显示重启按钮', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final device = FakeDeviceBridge()..pickedJson = '{"schema":1}';
    repository.nextImport = PageExtensionImport(
      catalog: _catalog(entries: [_builtinEntry(), _importedEntry()]),
      requiresRestart: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(service: service, device: device),
        ),
      ),
    );
    await _openManage(tester);

    await tester.tap(find.text('导入适配文件'));
    await tester.pumpAndSettle();

    expect(repository.imports, 1);
    expect(find.text('已导入，重启应用后生效'), findsOneWidget);
    expect(find.text('重启应用'), findsOneWidget);
  });
}
