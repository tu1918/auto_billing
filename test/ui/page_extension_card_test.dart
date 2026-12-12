import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/page_extensions.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/page_extensions.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';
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
  final toggles = <({PageMethod method, List<String> keys, bool enabled})>[];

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
  Future<PageExtensionCatalog> setPagesEnabled({
    required PageMethod method,
    required Iterable<String> keys,
    required bool enabled,
  }) async {
    toggles.add((method: method, keys: [...keys], enabled: enabled));
    return nextCatalog ?? catalog;
  }
}

PageExtension builtinTransfer() => PageExtension.fromJsonString(
  File('assets/pages/alipay_transfer.json').readAsStringSync(),
);

PageExtension importedExtension() => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.imported",
  "name": "示例导入规则",
  "appName": "示例应用",
  "priority": 120,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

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
    packageName: extension.match.packageName,
    method: pageMethodOf(extension),
  );
}

PageExtensionEntry _importedEntry({bool active = true}) {
  final extension = importedExtension();
  return PageExtensionEntry(
    source: '/tmp/demo.imported.json',
    origin: PageExtensionOrigin.imported,
    label: extension.name,
    text: jsonEncode(extension.toJson()),
    active: active,
    extension: extension,
    packageName: extension.match.packageName,
    method: pageMethodOf(extension),
  );
}

PageExtensionEntry _withdrawEntry({bool active = true}) {
  final extension = PageExtension.fromJsonString(
    File('assets/pages/alipay_withdraw.json').readAsStringSync(),
  );
  return PageExtensionEntry(
    source: 'assets/pages/alipay_withdraw.json',
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: active,
    active: active,
    extension: extension,
    packageName: extension.match.packageName,
    method: pageMethodOf(extension),
  );
}

PageExtensionCatalog _catalog({
  List<PageExtension>? extensions,
  List<PageExtensionEntry> entries = const [],
  List<String> errors = const [],
  Set<String> disabledTree = const {},
  Set<String> disabledOcr = const {},
}) => PageExtensionCatalog(
  extensions: extensions ?? const [],
  entries: entries,
  errors: errors,
  revision: 1,
  disabledTree: disabledTree,
  disabledOcr: disabledOcr,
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
    onExtensionsChanged: (extensions, _, _) async {
      onInjected([...extensions]);
    },
  );
  await service.load();
  return service;
}

Future<UiPrefsUseCase> _prefs() async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  await prefs.load();
  return prefs;
}

Future<void> _openManage(WidgetTester tester) async {
  await tester.tap(find.text('无障碍识别管理'));
  await tester.pumpAndSettle();
}

Future<void> _expandSection(WidgetTester tester, String method) async {
  await tester.tap(find.byKey(ValueKey('page-section-$method')));
  await tester.pumpAndSettle();
}

Future<void> _expandApp(WidgetTester tester, String packageName) async {
  final finder = find.byKey(ValueKey('page-app-tile-tree-$packageName'));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('入口显示无障碍识别管理并进入管理页', (tester) async {
    final repository = _Repository(
      _catalog(
        entries: [_builtinEntry()],
        errors: const ['导入的适配文件 1：不是有效的 JSON'],
      ),
    );
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );

    expect(find.text('无障碍识别管理'), findsOneWidget);
    expect(find.text('页面适配'), findsNothing);

    await _openManage(tester);

    expect(find.text('无障碍识别管理'), findsOneWidget);
    expect(find.text('页面文字识别'), findsOneWidget);
    expect(find.text('截图识别'), findsOneWidget);
    expect(find.byKey(const ValueKey('page-read-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-ocr-switch')), findsOneWidget);
    expect(find.text('导入适配文件'), findsOneWidget);
    await _expandSection(tester, 'tree');
    expect(
      find.byKey(const ValueKey('page-app-tree-com.eg.android.AlipayGphone')),
      findsOneWidget,
    );
  });

  testWidgets('管理页总开关与说明', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);

    LedgerSwitch pageSwitch(String key) => tester.widget<LedgerSwitch>(
      find.ancestor(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(LedgerSwitch),
      ),
    );

    expect(
      pageSwitch('page-ocr-switch').onChanged,
      isNull,
      reason: '读页面文字关闭时截图识别不可开启',
    );

    await tester.tap(find.byKey(const ValueKey('page-read-switch')));
    await tester.pumpAndSettle();
    expect(prefs.pageReadEnabled, isTrue);
    expect(pageSwitch('page-ocr-switch').onChanged, isNotNull);

    await tester.tap(find.byTooltip('说明'));
    await tester.pumpAndSettle();
    expect(find.textContaining('两个总开关关闭后'), findsOneWidget);
  });

  testWidgets('应用批量开关按页面键保存并提示重启', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();
    repository.nextCatalog = _catalog(
      entries: [_builtinEntry(enabled: false, active: false)],
      disabledTree: {
        'alipay.transfer',
        packagePageKey('com.eg.android.AlipayGphone'),
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);
    await _expandSection(tester, 'tree');

    await tester.tap(
      find.byKey(const ValueKey('page-app-tree-com.eg.android.AlipayGphone')),
    );
    await tester.pumpAndSettle();

    expect(repository.toggles.single.method, PageMethod.tree);
    expect(repository.toggles.single.keys, contains('alipay.transfer'));
    expect(
      repository.toggles.single.keys,
      contains(packagePageKey('com.eg.android.AlipayGphone')),
    );
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('部分页面开启时应用开关显示为开，关闭会停用全部', (tester) async {
    final repository = _Repository(
      _catalog(
        entries: [_builtinEntry(), _withdrawEntry(active: false)],
        disabledTree: {'alipay.withdraw'},
      ),
    );
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);
    await _expandSection(tester, 'tree');
    await _expandApp(tester, 'com.eg.android.AlipayGphone');

    final switchFinder = find.byKey(
      const ValueKey('page-app-tree-com.eg.android.AlipayGphone'),
    );
    final switchWidget = tester.widget<LedgerSwitch>(
      find.ancestor(of: switchFinder, matching: find.byType(LedgerSwitch)),
    );
    expect(switchWidget.value, isTrue);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(repository.toggles.single.enabled, isFalse);
    expect(repository.toggles.single.keys, contains('alipay.transfer'));
    expect(repository.toggles.single.keys, contains('alipay.withdraw'));
  });

  testWidgets('iOS 不显示 Android 的两个总开关', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final repository = _Repository(_catalog(entries: [_builtinEntry()]));
      final service = await _serviceFor(repository, (_) {});
      final prefs = await _prefs();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageExtensionCard(
              service: service,
              device: FakeDeviceBridge(),
              prefs: prefs,
            ),
          ),
        ),
      );
      await _openManage(tester);

      expect(find.byKey(const ValueKey('page-read-switch')), findsNothing);
      expect(find.byKey(const ValueKey('page-ocr-switch')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('页面开关只传该页的键，停用后显示状态', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();
    repository.nextCatalog = _catalog(
      entries: [_builtinEntry(enabled: false, active: false)],
      disabledTree: {'alipay.transfer'},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);
    await _expandSection(tester, 'tree');
    await _expandApp(tester, 'com.eg.android.AlipayGphone');

    await tester.tap(
      find.byKey(const ValueKey('page-switch-tree-alipay.transfer')),
    );
    await tester.pumpAndSettle();

    expect(repository.toggles.single.method, PageMethod.tree);
    expect(repository.toggles.single.keys, ['alipay.transfer']);
    expect(repository.toggles.single.enabled, isFalse);
    expect(find.text('已停用'), findsOneWidget);
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('导入文件可编辑并保存', (tester) async {
    final repository = _Repository(
      _catalog(entries: [_builtinEntry(), _importedEntry()]),
    );
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();
    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      requiresRestart: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);
    await _expandSection(tester, 'tree');
    await _expandApp(tester, 'com.example.pay');

    expect(find.text('示例导入规则'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('编辑「示例导入规则」'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(repository.updates.single.source, '/tmp/demo.imported.json');
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('导入文件删除后出现重启按钮', (tester) async {
    final repository = _Repository(_catalog(entries: [_importedEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();
    repository.nextCatalog = _catalog();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);
    await _expandSection(tester, 'tree');
    await _expandApp(tester, 'com.example.pay');

    await tester.ensureVisible(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(repository.deleted.single, '/tmp/demo.imported.json');
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('无法读取的文件可删除', (tester) async {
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
    final prefs = await _prefs();
    repository.nextCatalog = _catalog(entries: [_builtinEntry()]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: FakeDeviceBridge(),
            prefs: prefs,
          ),
        ),
      ),
    );
    await _openManage(tester);

    expect(find.textContaining('与内置规则使用同一个 id'), findsOneWidget);
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(repository.deleted.single, '/tmp/duplicate.json');
    expect(find.textContaining('与内置规则使用同一个 id'), findsNothing);
    expect(find.text('重启应用'), findsOneWidget);
  });

  testWidgets('管理页可导入适配文件', (tester) async {
    final repository = _Repository(_catalog(entries: [_builtinEntry()]));
    final service = await _serviceFor(repository, (_) {});
    final prefs = await _prefs();
    final device = FakeDeviceBridge()..pickedJson = '{"schema":1}';
    repository.nextImport = PageExtensionImport(
      catalog: _catalog(entries: [_builtinEntry(), _importedEntry()]),
      requiresRestart: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageExtensionCard(
            service: service,
            device: device,
            prefs: prefs,
          ),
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
