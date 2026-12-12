import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/report_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/account_merge_dialog.dart';
import 'package:flowledger/ui/widgets/accounts_view.dart';
import 'package:flowledger/ui/widgets/add_account_dialog.dart';
import 'package:flowledger/ui/widgets/ledger_form_dialog.dart';
import 'package:flowledger/ui/widgets/ledger_modal_sheet.dart';
import 'package:flowledger/ui/widgets/planning_entry_dialog.dart';

const _cupertino = '''
{
  "schema": 1,
  "id": "cupertino-controls",
  "name": "Cupertino 控件",
  "version": 1,
  "light": {"seed": "#007AFF"},
  "components": {"controlStyle": "cupertino"}
}
''';

final class _FixedClock implements Clock {
  @override
  DateTime now() => DateTime(2026, 12, 11, 12);
}

final class _SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Account _account(String id, String name) => Account(
  id: id,
  displayName: name,
  type: AccountType.cash,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

void useNarrowSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(375, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<LedgerSession> emptySession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

Future<void> pumpDialog(WidgetTester tester, WidgetBuilder builder) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino)),
      home: Scaffold(body: Builder(builder: builder)),
    ),
  );
}

void main() {
  testWidgets('Cupertino 计划弹窗切「转移」不渲染错误块', (tester) async {
    final view = LedgerView(
      accounts: [_account('a', '现金'), _account('b', '微信零钱')],
      txns: const [],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
    );
    await pumpDialog(tester, (context) {
      return Center(
        child: TextButton(
          onPressed: () => showPlanningEntryDialog(
            context,
            view: view,
            now: DateTime(2026, 12, 11),
          ),
          child: const Text('open'),
        ),
      );
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('添加未来收支'), findsOneWidget);

    await tester.tap(find.text('转移'));
    await tester.pump();
    final error = tester.takeException();
    expect(error, isNull, reason: '转移分支构建异常: $error');
    await tester.pumpAndSettle();
    expect(find.text('转出账户'), findsOneWidget);
    expect(find.text('转入账户'), findsOneWidget);
  });

  testWidgets('合并账户弹层窄屏只显示保留账户单列表', (tester) async {
    useNarrowSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  unawaited(
                    showAccountMergeDialog(
                      context,
                      accounts: [
                        _account('a', '现金'),
                        _account('b', '微信零钱'),
                        _account('c', '招行储蓄卡'),
                      ],
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(BottomSheet), findsOneWidget, reason: '合并应从底部弹出');
    expect(find.text('待合并账户'), findsNothing);
    expect(find.text('选择保留账户'), findsOneWidget);
    for (final id in ['a', 'b', 'c']) {
      expect(find.byKey(ValueKey('account-merge-into-$id')), findsOneWidget);
    }
  });

  testWidgets('底部弹层固定操作区避开键盘与手势区', (tester) async {
    tester.view.physicalSize = const Size(375, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.only(bottom: 24),
            viewInsets: EdgeInsets.only(bottom: 280),
          ),
          child: Scaffold(
            body: LedgerModalSheet(
              title: '超长表单',
              footer: Row(
                children: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  const Spacer(),
                  FilledButton(onPressed: () {}, child: const Text('保存')),
                ],
              ),
              child: Column(
                children: [
                  for (var i = 0; i < 60; i++) ListTile(title: Text('内容 $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final actionRect = tester.getRect(find.text('保存'));
    expect(
      actionRect.bottom,
      lessThanOrEqualTo(700 - 280),
      reason: '固定操作区应避开键盘 inset',
    );
  });

  testWidgets('Cupertino 表单弹窗确认键保留调用方 key', (tester) async {
    await pumpDialog(tester, (context) {
      return Center(
        child: TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => LedgerFormDialog(
              title: const Text('弹窗标题文字'),
              confirmLabel: '保存',
              confirmKey: const ValueKey('dialog-save'),
              onConfirm: () => Navigator.of(context).pop('saved'),
              child: const Text('内容'),
            ),
          ),
          child: const Text('open'),
        ),
      );
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('dialog-save')));
    await tester.pumpAndSettle();
    expect(find.text('弹窗标题文字'), findsNothing);
  });

  testWidgets('合并账户弹窗横屏内容超高时可滚动', (tester) async {
    tester.view.physicalSize = const Size(800, 375);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  unawaited(
                    showAccountMergeDialog(
                      context,
                      accounts: [
                        for (var i = 0; i < 8; i++)
                          _account('account-$i', '很长的账户名称 $i'),
                      ],
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '超高弹层内容应可滚动');
    expect(find.byType(BottomSheet), findsOneWidget, reason: '合并应从底部弹出');
    expect(find.text('选择保留账户'), findsOneWidget);
  });

  testWidgets('Cupertino 表单弹窗标题与字段标签不重叠', (tester) async {
    await pumpDialog(tester, (context) {
      return Center(
        child: TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => LedgerFormDialog(
              title: const Text('弹窗标题文字'),
              confirmLabel: '保存',
              child: TextFormField(
                initialValue: '小明',
                decoration: const InputDecoration(labelText: '昵称'),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      );
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final titleRect = tester.getRect(find.text('弹窗标题文字'));
    final labelRect = tester.getRect(find.text('昵称'));
    expect(
      labelRect.top,
      greaterThanOrEqualTo(titleRect.bottom),
      reason: '浮动标签不应与弹窗标题重叠',
    );
  });

  testWidgets('计划弹窗字段标签不与上方控件重叠', (tester) async {
    final view = LedgerView(
      accounts: [_account('a', '现金'), _account('b', '微信零钱')],
      txns: const [],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
    );
    await pumpDialog(tester, (context) {
      return Center(
        child: TextButton(
          onPressed: () => showPlanningEntryDialog(
            context,
            view: view,
            now: DateTime(2026, 12, 11),
          ),
          child: const Text('open'),
        ),
      );
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final dateRect = tester.getRect(
      find.byKey(const ValueKey('planning-date')),
    );
    final windowLabelRect = tester.getRect(find.text('大约几天（可选）'));
    expect(
      windowLabelRect.top,
      greaterThanOrEqualTo(dateRect.bottom + 4),
      reason: '「大约几天」标签与日期按钮之间应留出浮动标签空间',
    );
  });

  testWidgets('账户批量底栏窄屏不溢出', (tester) async {
    useNarrowSurface(tester);
    final session = await emptySession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AccountsView(
            session: session,
            claim: ClaimAccountUseCase(session: session),
            accountPrefs: AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
            merge: MergeAccountsUseCase(session: session),
            batchMode: true,
            onBatchExit: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '批量底栏不应溢出');
    expect(find.text('删除'), findsOneWidget);
  });

  testWidgets('信贷账户名称 helper 支持两行', (tester) async {
    await pumpDialog(tester, (context) {
      return Center(
        child: TextButton(
          onPressed: () => showAddAccountDialog(context),
          child: const Text('open'),
        ),
      );
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('信贷账户'));
    await tester.pumpAndSettle();

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    final decorated = fields.where((f) => f.decoration?.helperText != null);
    expect(decorated, isNotEmpty);
    for (final field in decorated) {
      expect(
        field.decoration?.helperMaxLines,
        greaterThanOrEqualTo(2),
        reason: 'helper「${field.decoration?.helperText}」不应被截断',
      );
    }
  });

  testWidgets('报表汇总数值窄屏不省略', (tester) async {
    tester.view.physicalSize = const Size(375, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _FixedClock(),
      idGen: _SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final store = MemoryStore();
    await store.append([
      Parsed(
        id: 't1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 12, 11, 12),
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '现金',
            occurredAt: DateTime(2026, 12, 11, 10),
            amountCents: 254100,
            direction: Direction.outflow,
            counterparty: 'TestCo',
            description: '',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
    ], base: 0);
    final session2 = LedgerSession(
      store: store,
      clock: _FixedClock(),
      idGen: _SeqIdGen(),
      deviceId: 'dev',
    );
    await session2.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReportPage(session: session2)),
      ),
    );
    await tester.pumpAndSettle();

    final valueText = find.text('¥ -2541.00');
    expect(valueText, findsOneWidget, reason: '结余数值不应被省略号截断');
    expect(
      find.ancestor(of: valueText, matching: find.byType(FittedBox)),
      findsOneWidget,
      reason: '长数值应缩放显示而不是截断',
    );
  });
}
