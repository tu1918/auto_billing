import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/home_page.dart';

import 'fake_device_bridge.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  if (ops.isNotEmpty) await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

List<Op> sampleOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 6, 9),
        amountCents: 20000,
        direction: Direction.inflow,
        counterparty: '张三',
        description: '转账备注',
        externalId: '1',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
  AccountClaimed(
    id: 'c1',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:零钱',
    name: '微信零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 10000,
  ),
];

List<Op> twoAccountOps() => [
  ...sampleOps(),
  AccountClaimed(
    id: 'c2',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:招商银行储蓄卡',
    name: '招商银行储蓄卡',
    type: AccountType.bankCard,
    openingBalanceCents: 100000,
  ),
];

List<Op> duplicateOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      for (final row in [1, 2])
        TxnDraft(
          accountHint: '零钱',
          occurredAt: DateTime(2026, 11, 9, 10, row - 1),
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '',
          description: '午饭',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: row,
        ),
    ],
    issues: const [],
  ),
];

Future<void> pumpHome(
  WidgetTester tester,
  LedgerSession session, {
  VoidCallback? onImport,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: HomePage(
        session: session,
        claim: ClaimAccountUseCase(session: session),
        merge: MergeAccountsUseCase(session: session),
        editTxn: EditTxnUseCase(session: session),
        confirmMerge: ConfirmTxnMergeUseCase(session: session),
        rejectMerge: RejectTxnMergeUseCase(session: session),
        linkPaths: LinkPathsUseCase(session: session),
        addTxn: AddTxnUseCase(session: session),
        deleteTxn: DeleteTxnUseCase(session: session),
        dataDirectory: '/data/user/0/com.tuxjie.flowledger/files/ledger',
        device: FakeDeviceBridge(),
        onImport: onImport,
      ),
    ),
  );
}

void main() {
  testWidgets('默认显示总资产与流水，筛选默认收起', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('流水账本'), findsOneWidget);
    expect(find.text('总资产'), findsOneWidget);
    expect(find.text('¥ 300.00'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('自动记账采集'), findsNothing);

    expect(find.text('筛选'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '本月'), findsNothing);

    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '本月'), findsOneWidget);
  });

  testWidgets('点击流水打开详情', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();

    expect(find.text('流水详情'), findsOneWidget);
    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('2026-11-06 09:00:00'), findsOneWidget);
    expect(find.text('单号'), findsOneWidget);
  });

  testWidgets('空账本显示总资产与流水空状态', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    expect(find.text('¥ 0.00'), findsOneWidget);
    expect(find.text('还没有流水'), findsOneWidget);
  });

  testWidgets('右上角是导入与设置，点击都会回调或打开设置', (tester) async {
    var tapped = false;
    final session = await sessionWith(const []);
    await pumpHome(tester, session, onImport: () => tapped = true);

    expect(find.byTooltip('导入账单'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.byTooltip('账户与余额'), findsNothing);
    expect(find.byTooltip('流水'), findsNothing);

    await tester.tap(find.byTooltip('导入账单'));
    expect(tapped, isTrue);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('数据与诊断'), findsOneWidget);
    expect(find.text('当前平台不支持通知与短信采集。'), findsOneWidget);
    expect(find.text('op 记录 0 条'), findsOneWidget);
    expect(
      find.text('/data/user/0/com.tuxjie.flowledger/files/ledger'),
      findsOneWidget,
    );
  });

  testWidgets('点账户页签显示账户视图与默认图标', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.widgetWithText(Tab, '账户'));
    await tester.pumpAndSettle();

    expect(find.text('1 个账户'), findsOneWidget);
    expect(find.text('微信零钱'), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);
    expect(find.byIcon(Icons.wechat), findsOneWidget);
  });

  testWidgets('左右滑动可以切换到账户视图', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('1 个账户'), findsOneWidget);
    expect(find.text('微信零钱'), findsOneWidget);
  });

  testWidgets('窄屏下首页与账户视图不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('总资产'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, '账户'));
    await tester.pumpAndSettle();
    expect(find.text('1 个账户'), findsOneWidget);
  });

  testWidgets('疑似同一笔可以合并为一笔', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    expect(find.text('疑似同一笔'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    expect(find.text('合并为一笔'), findsOneWidget);

    await tester.tap(find.text('合并为一笔'));
    await tester.pumpAndSettle();

    expect(find.text('疑似同一笔'), findsNothing);
    expect(session.view.txns, hasLength(1));
    expect(find.text('午饭'), findsOneWidget);
  });

  testWidgets('疑似同一笔可以指定保留哪一笔', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('merge-candidate-keep-txn:r1:2')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并为一笔'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(session.view.txns.single.id, 'txn:r1:2');
  });

  testWidgets('疑似同一笔可以拒绝合并', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('不是同一笔'));
    await tester.pumpAndSettle();

    expect(find.text('疑似同一笔'), findsNothing);
    expect(session.view.txns, hasLength(2));
    expect(find.text('午饭'), findsNWidgets(2));
  });

  testWidgets('可以任选两笔手动合并，并确认保留哪一笔', (tester) async {
    final session = await sessionWith([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 12),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '',
            description: '午饭',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 18),
            amountCents: 2500,
            direction: Direction.outflow,
            counterparty: '',
            description: '晚饭',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 2,
          ),
        ],
        issues: const [],
      ),
    ]);
    await pumpHome(tester, session);
    expect(find.text('午饭'), findsOneWidget);
    expect(find.text('晚饭'), findsOneWidget);

    // 流水按时间倒序显示，最后一行是较早的「午饭」。
    await tester.tap(find.byTooltip('更多操作').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('与其他流水合并…'));
    await tester.pumpAndSettle();

    // 选择另一笔「晚饭」。
    final pick = find.byKey(const ValueKey('merge-pick-txn:r1:2'));
    await tester.ensureVisible(pick);
    await tester.tap(pick);
    await tester.pumpAndSettle();

    // 二次确认里选择保留「晚饭」。
    final keep = find.byKey(const ValueKey('merge-keep-txn:r1:2'));
    await tester.ensureVisible(keep);
    await tester.tap(keep);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认合并'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(session.view.txns.single.description, '晚饭');
    expect(session.view.txns.single.amountCents, 2500);
    expect(find.text('晚饭'), findsOneWidget);
    expect(find.text('午饭'), findsNothing);
  });

  testWidgets('底部 + 可以手动添加流水', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    expect(find.byTooltip('添加流水'), findsOneWidget);
    await tester.tap(find.byTooltip('添加流水'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '12.50',
    );
    await tester.enterText(find.widgetWithText(TextFormField, '说明（可选）'), '地铁');
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('地铁'), findsOneWidget);
    expect(find.text('-¥ 12.50'), findsOneWidget);
  });

  testWidgets('手动添加流水时可以附带资金转移与补回', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('添加流水'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '12.50',
    );
    await tester.enterText(find.widgetWithText(TextFormField, '说明（可选）'), '地铁');

    final transferSwitch = find.widgetWithText(SwitchListTile, '同时记录资金转移');
    await tester.ensureVisible(transferSwitch);
    await tester.tap(transferSwitch);
    await tester.pumpAndSettle();

    // 转移金额默认跟这笔流水的金额一致。
    expect(
      tester
          .widget<TextFormField>(find.widgetWithText(TextFormField, '转移金额（元）'))
          .controller
          ?.text,
      '12.50',
    );

    final repay = find.widgetWithText(CheckboxListTile, '需要补回');
    await tester.ensureVisible(repay);
    await tester.tap(repay);
    await tester.pumpAndSettle();

    expect(find.textContaining('需要补入 ¥ 12.50'), findsOneWidget);
    expect(find.textContaining('需要补出 ¥ 12.50'), findsOneWidget);

    final submit = find.widgetWithText(FilledButton, '添加');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(session.view.groups, hasLength(1));
    expect(session.view.borrows.single.outstandingCents, 1250);
    expect(session.view.borrowPositionsCents['acct:招商银行储蓄卡'], 1250);
    expect(session.view.borrowPositionsCents['acct:零钱'], -1250);
    expect(find.text('已添加流水与资金转移'), findsOneWidget);
  });

  testWidgets('行内菜单可以把现有流水改成资金转移并设置补回', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();

    expect(find.text('改为资金转移'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, '需要补回'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要补入 ¥ 200.00'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(
      session.view.txns
          .firstWhere((txn) => txn.id == 'txn:r1:1')
          .flow,
      FlowKind.transfer,
    );
    expect(session.view.groups, hasLength(1));
    expect(session.view.borrows.single.amountCents, 20000);
    expect(session.view.borrowPositionsCents['acct:招商银行储蓄卡'], 20000);
    expect(session.view.borrowPositionsCents['acct:零钱'], -20000);
    expect(find.text('已改为资金转移，需要补回'), findsOneWidget);
  });

  testWidgets('账户页的 + 添加账户而不是流水', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.widgetWithText(Tab, '账户'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('添加流水'), findsNothing);
    expect(find.byTooltip('添加账户'), findsOneWidget);

    await tester.tap(find.byTooltip('添加账户'));
    await tester.pumpAndSettle();
    expect(find.text('添加账户'), findsWidgets);

    await tester.enterText(find.widgetWithText(TextFormField, '账户名称'), '零钱通');
    await tester.enterText(
      find.widgetWithText(TextFormField, '当前余额（元）'),
      '500.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    expect(session.view.txns, isEmpty);
    expect(session.view.accounts, hasLength(1));
    expect(session.view.accounts.single.id, 'acct:零钱通');
    expect(session.view.assetsCents, 50000);
    expect(find.text('已添加「零钱通」'), findsOneWidget);
  });

  testWidgets('滑到账户页后底部按钮也变成添加账户', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    expect(find.byTooltip('添加流水'), findsOneWidget);

    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('1 个账户'), findsOneWidget);
    expect(find.byTooltip('添加流水'), findsNothing);
    expect(find.byTooltip('添加账户'), findsOneWidget);
  });

  testWidgets('账户页的「管理」打开统一账户管理', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.widgetWithText(Tab, '账户'));
    await tester.pumpAndSettle();
    expect(find.text('添加'), findsNothing);
    expect(find.text('合并'), findsNothing);

    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();

    expect(find.text('账户管理'), findsOneWidget);
    expect(find.text('1 个账户'), findsOneWidget);
    expect(find.byTooltip('管理「微信零钱」'), findsOneWidget);
    expect(find.text('添加账户'), findsOneWidget);
  });

  testWidgets('debug 包可以手动重新处理历史流水', (tester) async {
    final store = MemoryStore();
    final session = LedgerSession(
      store: store,
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await pumpHome(tester, session);

    expect(find.byTooltip('重新处理流水'), findsOneWidget);
    expect(find.text('晚饭'), findsNothing);

    await store.append([
      Parsed(
        id: 'p2',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r2',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 18),
            amountCents: 2500,
            direction: Direction.outflow,
            counterparty: '',
            description: '晚饭',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
        ],
        issues: const [],
      ),
    ], base: await store.version());

    // 绕过会话直接落库：页面仍是旧视图，刷新后才重算。
    expect(find.text('晚饭'), findsNothing);
    expect(session.view.txns, isEmpty);

    await tester.tap(find.byTooltip('重新处理流水'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('晚饭'), findsOneWidget);
    expect(find.text('已重新处理 1 笔流水'), findsOneWidget);
  });

  testWidgets('详情里可以修改收支状态', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-edit-flow')));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(of: find.byType(SimpleDialog), matching: find.text('支出')),
    );
    await tester.pumpAndSettle();

    expect(session.view.txns.single.flow, FlowKind.expense);
    expect(find.text('已改为支出'), findsOneWidget);
  });

  testWidgets('删除流水在详情底部，二次确认后从列表消失', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();

    // 行内菜单不再提供删除。
    expect(find.text('删除流水…'), findsNothing);

    final deleteButton = find.byKey(const ValueKey('txn-delete'));
    await tester.ensureVisible(deleteButton);
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(find.text('删除这笔流水？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(session.view.txns, isEmpty);
    expect(find.text('张三'), findsNothing);
    expect(find.text('已删除'), findsOneWidget);
  });
}
