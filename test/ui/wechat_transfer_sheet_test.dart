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
  WechatTransferEventKind state = WechatTransferEventKind.initiated,
}) => WechatTransferView(
  transferId: id,
  state: state,
  amountCents: amountCents,
  occurredAt: t0,
  counterparty: counterparty,
  sourceRawId: id,
  accountHint: accountHint,
);

WechatTransferNotice notice({
  WechatTransferEventKind kind = WechatTransferEventKind.confirmed,
  List<String> candidates = const ['raw:a', 'raw:b'],
}) => WechatTransferNotice(
  kind: kind,
  sourceRawId: 'raw:notice',
  recordedAt: t0,
  candidateTransferIds: candidates,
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
                  ),
                  candidates: [
                    transfer(id: 'raw:a', counterparty: '方晶'),
                    transfer(
                      id: 'raw:b',
                      counterparty: '李四',
                      amountCents: 200,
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
                notice: notice(candidates: const []),
                candidates: const [],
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

  testWidgets('U-05 独立区块显示三个桶的条数，全空时不显示', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: WechatTransferCard(
        inbox: WechatTransferState.empty(),
      ))),
    );
    expect(find.text('微信转账'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WechatTransferCard(
            inbox: WechatTransferState(
              transfers: [transfer(), transfer(id: 'raw:init2')],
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
}
