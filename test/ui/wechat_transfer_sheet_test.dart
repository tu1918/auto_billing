import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/ui/widgets/wechat_transfer_sheet.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

WechatTransferView transfer({
  String id = 'raw:init',
  String counterparty = '方晶',
  int? amountCents = 100,
  String? accountHint = '零钱',
  bool accountInferred = false,
  WechatTransferEventKind state = WechatTransferEventKind.initiated,
}) => WechatTransferView(
  transferId: id,
  state: state,
  amountCents: amountCents,
  occurredAt: t0,
  counterparty: counterparty,
  sourceRawId: id,
  accountHint: accountHint,
  accountInferred: accountInferred,
);

WechatTransferNotice notice({
  WechatTransferEventKind kind = WechatTransferEventKind.confirmed,
  List<String> candidates = const ['raw:a', 'raw:b'],
  String counterparty = '',
  int? amountCents,
  DateTime? occurredAt,
  DateTime? receivedAt,
  String rawId = 'raw:notice',
}) => WechatTransferNotice(
  kind: kind,
  sourceRawId: rawId,
  recordedAt: t0,
  occurredAt: occurredAt ?? t0,
  counterparty: counterparty,
  amountCents: amountCents,
  candidateTransferIds: candidates,
  receivedAt: receivedAt,
);

void main() {
  testWidgets('U-02 账户选择面板列出候选账户', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showWechatTransferAccountSheet(
                  context,
                  transfer: transfer(accountHint: null),
                  accounts: const [
                    Account(
                      id: 'acct:零钱通',
                      displayName: '零钱通',
                      type: AccountType.investment,
                      claimed: true,
                      openingBalanceCents: 0,
                      countsAsAsset: true,
                    ),
                  ],
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('选择出账账户'), findsOneWidget);
    await tester.tap(find.text('零钱通'));
    await tester.pumpAndSettle();

    expect(selected, '零钱通');
  });

  testWidgets('U-02b 账户很多时选择面板可滚动，不撑破底部', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferAccountSheet(
                context,
                transfer: transfer(accountHint: null),
                accounts: [
                  for (var i = 0; i < 16; i++)
                    Account(
                      id: 'acct:$i',
                      displayName: '账户$i',
                      type: AccountType.investment,
                      claimed: true,
                      openingBalanceCents: 0,
                      countsAsAsset: true,
                    ),
                ],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('选择出账账户'), findsOneWidget);
  });

  testWidgets('U-03 匹配面板：页面同秒多笔列候选', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showWechatTransferMatchSheet(
                  context,
                  notice: notice(
                    kind: WechatTransferEventKind.refunded,
                    candidates: const ['raw:a', 'raw:b'],
                    counterparty: '方晶',
                    amountCents: 100,
                  ),
                  candidates: [
                    transfer(id: 'raw:a', counterparty: '方晶'),
                    transfer(id: 'raw:b', counterparty: '李四', amountCents: 200),
                  ],
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('匹配转账'), findsOneWidget);
    expect(find.text('方晶'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
    await tester.tap(find.text('李四'));
    await tester.pumpAndSettle();

    expect(selected, 'raw:b');
  });

  testWidgets('U-03b 无身份通知只提示打开详情页，不列候选', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferMatchSheet(
                context,
                notice: notice(candidates: const ['raw:a']),
                candidates: [transfer(id: 'raw:a', counterparty: '方晶')],
                available: [transfer(id: 'raw:a', counterparty: '方晶')],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.textContaining('去微信打开对应的转账详情页'), findsOneWidget);
    expect(find.text('方晶'), findsNothing);
  });

  testWidgets('U-03c 页面事件零候选时可以从待确认转账里手动指定', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showWechatTransferMatchSheet(
                  context,
                  notice: notice(
                    kind: WechatTransferEventKind.refunded,
                    candidates: const [],
                    counterparty: '方晶',
                    amountCents: 100,
                  ),
                  candidates: const [],
                  available: [transfer(id: 'raw:x', counterparty: '张三')],
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('张三'), findsOneWidget);
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(selected, 'raw:x');
  });

  testWidgets('U-03d 候选很多时匹配面板可滚动，不撑破底部', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferMatchSheet(
                context,
                notice: notice(candidates: const [], counterparty: '方晶'),
                candidates: const [],
                available: [
                  for (var i = 0; i < 16; i++)
                    transfer(id: 'raw:x$i', counterparty: '账户$i'),
                ],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('匹配转账'), findsOneWidget);
  });

  testWidgets('U-05 独立区块显示三个桶的条数，全空时不显示', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: WechatTransferCard(inbox: WechatTransferState.empty()),
        ),
      ),
    );
    expect(find.text('微信转账'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WechatTransferCard(
            inbox: WechatTransferState(
              transfers: [
                transfer(),
                transfer(id: 'raw:init2'),
              ],
              received: [notice()],
              refunded: [notice(kind: WechatTransferEventKind.refunded)],
              refunds: const [],
              intents: const [],
            ),
          ),
        ),
      ),
    );
    expect(find.text('微信转账'), findsOneWidget);
    expect(find.text('待确认 2'), findsOneWidget);
    expect(find.text('对方已收款 1'), findsOneWidget);
    expect(find.text('已退还·过期 1'), findsOneWidget);
  });

  testWidgets('U-06 推断账户在待确认行里明确标注', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: [transfer(accountInferred: true)],
                  received: const [],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.textContaining('零钱（页面推断）'), findsOneWidget);
  });

  testWidgets('U-07 缺出账账户时在行下直接点账户，不用再进一层', (tester) async {
    final assigned = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: [transfer(accountHint: null)],
                  received: const [],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (target, hint) async {
                  assigned.add('${target.transferId}|$hint');
                },
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.textContaining('方晶 · ¥1.00'), findsOneWidget);
    expect(find.textContaining('未确认出账账户'), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionChip, '零钱'));
    await tester.pumpAndSettle();

    expect(assigned, ['raw:init|零钱']);
    expect(find.textContaining('方晶 · ¥1.00'), findsNothing);
  });

  testWidgets('U-08 已收款记录显示实际收款时间，不显示采集时间', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: const [],
                  received: [
                    notice(
                      counterparty: '方筱艳',
                      amountCents: 100,
                      occurredAt: DateTime(2026, 12, 9, 20, 0, 29),
                      receivedAt: DateTime(2026, 12, 9, 20, 4, 31),
                    ),
                  ],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.textContaining('已收款时间 2026-12-09 20:04:31'), findsOneWidget);
    expect(find.textContaining('2026-11-14 10:30:00'), findsNothing);
  });

  testWidgets('U-09 已收款记录的三项操作合并在行尾菜单', (tester) async {
    String? addedRawId;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: const [],
                  received: [notice(amountCents: 100)],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (value) async {
                  addedRawId = value.sourceRawId;
                },
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('匹配'), findsNothing);
    expect(find.text('添加'), findsNothing);
    expect(find.text('忽略'), findsNothing);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('匹配转账'), findsOneWidget);
    expect(find.text('添加流水'), findsOneWidget);
    expect(find.text('忽略'), findsOneWidget);

    await tester.tap(find.text('添加流水'));
    await tester.pumpAndSettle();

    expect(addedRawId, 'raw:notice');
  });

  testWidgets('U-10 checklist 进入多选并可批量忽略', (tester) async {
    final ignored = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: const [],
                  received: [
                    notice(amountCents: 100, rawId: 'raw:100'),
                    notice(
                      amountCents: 200,
                      candidates: const [],
                      rawId: 'raw:200',
                    ),
                  ],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (rawId) async => ignored.add(rawId),
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('批量操作'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(find.byTooltip('更多操作'), findsNothing);

    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 条'), findsOneWidget);

    await tester.tap(find.text('忽略所选'));
    await tester.pumpAndSettle();
    expect(ignored, ['raw:100', 'raw:200']);
  });

  testWidgets('U-11 选择模式的右上角图标可全选', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: const [],
                  received: [
                    notice(amountCents: 100, rawId: 'raw:100'),
                    notice(amountCents: 200, rawId: 'raw:200'),
                  ],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('批量操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全选或取消全选'));
    await tester.pumpAndSettle();

    expect(find.text('已选 2 条'), findsOneWidget);
  });
  testWidgets('账户关闭时微信转账面板不显示账户推断与账户补选', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWechatTransferInboxSheet(
                context,
                inbox: WechatTransferState(
                  transfers: [
                    transfer(accountHint: null, accountInferred: true),
                  ],
                  received: const [],
                  refunded: const [],
                  refunds: const [],
                  intents: const [],
                ),
                txnsById: const {},
                accounts: const [],
                accountTrackingEnabled: false,
                onAssignAccount: (_) async {},
                onAssignAccountHint: (transfer, hint) async {},
                onMatch: (_) async {},
                onAdd: (_) async {},
                onIgnore: (_) async {},
                onTxnTap: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('待确认 1'), findsOneWidget);
    expect(find.textContaining('账户'), findsNothing);
    expect(find.text('其他'), findsNothing);
    expect(find.text('零钱'), findsNothing);
  });
}
