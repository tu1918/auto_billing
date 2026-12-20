import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  String account = '零钱',
  int amount = 1200,
  Direction direction = Direction.outflow,
  FlowHint hint = FlowHint.none,
  String description = '矿泉水',
  DateTime? at,
  int row = 0,
  String? externalId,
  TxnStatus status = TxnStatus.ok,
  PaymentLayer layer = PaymentLayer.leg,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at ?? t,
  amountCents: amount,
  direction: direction,
  counterparty: '便利店',
  description: description,
  externalId: externalId,
  status: status,
  flowHint: hint,
  rowIndex: row,
  layer: layer,
);

Evidence evidenceWith(List<TxnDraft> drafts) => fold([
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t,
    rawId: 'r1',
    parserVersion: 1,
    drafts: drafts,
    issues: const [],
  ),
]);

Op captured(String id, CaptureKind kind, DateTime at) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: at,
  source: kind,
  payload: '',
  occurredAt: at,
  meta: const {},
);

Op parsed(String id, String rawId, TxnDraft draft) => Parsed(
  id: id,
  deviceId: 'dev',
  recordedAt: draft.occurredAt,
  rawId: rawId,
  parserVersion: 1,
  drafts: [draft],
  issues: const [],
);

void main() {
  test('D-01 一个 Parsed 产出一笔流水与一个待认领账户', () {
    final view = derive(evidenceWith([draft()]));
    expect(view.txnsOf(), hasLength(1));
    expect(view.accounts.single.claimed, isFalse);
    expect(view.accounts.single.countsAsAsset, isFalse);
    expect(
      view.pending.where((p) => p.kind == PendingKind.unclaimedAccount),
      hasLength(1),
    );
  });

  test('D-02 收支只统计 income/expense', () {
    final view = derive(
      evidenceWith([
        draft(amount: 1200, direction: Direction.outflow, row: 0),
        draft(amount: 500, direction: Direction.inflow, row: 1),
        draft(
          amount: 999,
          direction: Direction.outflow,
          hint: FlowHint.transfer,
          row: 2,
        ),
      ]),
    );
    expect(view.expenseCents(DateTime(2026, 11)), 1200);
    expect(view.incomeCents(DateTime(2026, 11)), 500);
  });

  test('D-03 派生与证据顺序无关', () {
    final evidence = evidenceWith([
      draft(amount: 1200, row: 0),
      draft(amount: 500, direction: Direction.inflow, row: 1),
    ]);
    final reversed = evidenceWith([
      draft(amount: 500, direction: Direction.inflow, row: 1),
      draft(amount: 1200, row: 0),
    ]);
    final a = derive(evidence).txnsOf().map((txn) => txn.id).toList();
    final b = derive(reversed).txnsOf().map((txn) => txn.id).toList();
    expect(b, a);
  });

  test('D-04 流水 id 可复现', () {
    final evidence = evidenceWith([draft()]);
    final first = derive(evidence).txnsOf().single.id;
    final second = derive(evidence).txnsOf().single.id;
    expect(first, second);
    expect(first, 'txn:r1:0');
  });

  test('D-05 同源等额流水不塌缩，留下疑似同一笔', () {
    final view = derive(
      evidenceWith([
        draft(amount: 1200, row: 0),
        draft(amount: 1200, at: t.add(const Duration(minutes: 1)), row: 1),
      ]),
    );
    expect(view.txnsOf(), hasLength(2));
    final pending = view.pending
        .where((item) => item.kind == PendingKind.mergeCandidate)
        .toList();
    expect(pending, hasLength(1));
    expect(
      pending.single.candidateTxnIds,
      containsAll(<String>['txn:r1:0', 'txn:r1:1']),
    );
  });

  test('D-06 合并取页面显式的时间与商户', () {
    final pageAt = t.add(const Duration(minutes: 1));
    final view = derive(
      fold([
        RawCaptured(
          id: 'raw-notify',
          deviceId: 'dev',
          recordedAt: t,
          source: CaptureKind.wechatNotify,
          payload: '',
          occurredAt: t,
          meta: const {},
        ),
        Parsed(
          id: 'p-notify',
          deviceId: 'dev',
          recordedAt: t,
          rawId: 'raw-notify',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '零钱',
              occurredAt: t,
              amountCents: 1200,
              direction: Direction.outflow,
              counterparty: '',
              description: '微信支付',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 0,
            ),
          ],
          issues: const [],
        ),
        RawCaptured(
          id: 'raw-page',
          deviceId: 'dev',
          recordedAt: pageAt,
          source: CaptureKind.wechatPage,
          payload: '',
          occurredAt: pageAt,
          meta: const {},
        ),
        Parsed(
          id: 'p-page',
          deviceId: 'dev',
          recordedAt: pageAt,
          rawId: 'raw-page',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '零钱',
              occurredAt: pageAt,
              amountCents: 1200,
              direction: Direction.outflow,
              counterparty: '咖啡店',
              description: '微信支付页面',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 0,
              timeExplicit: true,
              counterpartyExplicit: true,
            ),
          ],
          issues: const [],
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.id, 'txn:raw-notify:0');
    expect(view.txnsOf().single.occurredAt, pageAt);
    expect(view.txnsOf().single.counterparty, '咖啡店');
    expect(view.txnsOf().single.sources, {TxnSource.notify, TxnSource.page});
  });

  test('D-07 合并描述取账单原文', () {
    final view = derive(
      fold([
        captured('raw-notify', CaptureKind.wechatNotify, t),
        parsed(
          'p-notify',
          'raw-notify',
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t,
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '',
            description: '微信支付通知',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ),
        captured(
          'raw-csv',
          CaptureKind.csvWechat,
          t.add(const Duration(minutes: 1)),
        ),
        parsed(
          'p-csv',
          'raw-csv',
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t.add(const Duration(minutes: 1)),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '便利店',
            description: '便利店',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
            timeExplicit: true,
            counterpartyExplicit: true,
          ),
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.description, '便利店');
  });

  test('D-08 合并保留账单的显式转账标记', () {
    final view = derive(
      fold([
        captured('raw-notify', CaptureKind.wechatNotify, t),
        parsed(
          'p-notify',
          'raw-notify',
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t,
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '',
            description: '微信支付通知',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ),
        captured(
          'raw-csv',
          CaptureKind.csvWechat,
          t.add(const Duration(minutes: 1)),
        ),
        parsed(
          'p-csv',
          'raw-csv',
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t.add(const Duration(minutes: 1)),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '',
            description: '零钱提现',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.transfer,
            rowIndex: 1,
            timeExplicit: true,
          ),
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.id, 'txn:raw-notify:0');
    expect(view.txnsOf().single.flow, FlowKind.transfer);
  });

  test('D-10 引用已删除流水的疑似同一笔不再出现在待处理', () {
    final view = derive(
      fold([
        Parsed(
          id: 'p1',
          deviceId: 'dev',
          recordedAt: t,
          rawId: 'r1',
          parserVersion: 1,
          drafts: [
            draft(amount: 1200, row: 0),
            draft(amount: 1200, at: t.add(const Duration(minutes: 1)), row: 1),
          ],
          issues: const [],
        ),
        TxnDeleted(id: 'd1', deviceId: 'dev', recordedAt: t, txnId: 'txn:r1:1'),
      ]),
    );
    expect(view.txnsOf(), hasLength(1));
    expect(
      view.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
  });

  test('D-11 退款行按单号前缀关联原笔', () {
    final view = derive(
      evidenceWith([
        draft(
          description: '高德顺风车',
          amount: 1598,
          externalId: '2026091623001496371455068043',
          status: TxnStatus.closed,
          row: 0,
        ),
        draft(
          description: '退款-高德顺风车订单',
          amount: 1598,
          direction: Direction.inflow,
          externalId: '2026091623001496371455068043_a_10560153001120085909528048_1_1598',
          status: TxnStatus.refunded,
          row: 1,
        ),
      ]),
    );

    expect(view.refundLinks, hasLength(1));
    expect(view.refundLinks.single.originalTxnId, 'txn:r1:0');
    expect(view.refundLinks.single.refundTxnId, 'txn:r1:1');
  });

  test('D-11b 跨月退款保留原月支出，并在退款月冲减支出', () {
    final view = derive(
      evidenceWith([
        draft(
          description: '高德顺风车',
          amount: 1598,
          externalId: 'T1',
          status: TxnStatus.closed,
          row: 0,
        ),
        draft(
          description: '退款-高德顺风车订单',
          amount: 1598,
          direction: Direction.inflow,
          externalId: 'T1_a_x_1_1598',
          status: TxnStatus.refunded,
          at: DateTime(2026, 12, 3, 12),
          row: 1,
        ),
      ]),
    );

    expect(view.expenseCents(DateTime(2026, 11)), 1598);
    expect(view.expenseCents(DateTime(2026, 12)), -1598);
    expect(view.expenseCents(DateTime(2026)), 0);
  });

  test('D-12 账户或金额对不上时不关联退款', () {
    final view = derive(
      evidenceWith([
        draft(
          description: '高德顺风车',
          amount: 1598,
          externalId: 'T1',
          status: TxnStatus.closed,
          row: 0,
        ),
        draft(
          description: '退款-高德顺风车订单',
          amount: 1600,
          direction: Direction.inflow,
          externalId: 'T1_a_x_1_1598',
          status: TxnStatus.refunded,
          row: 1,
        ),
      ]),
    );

    expect(view.refundLinks, isEmpty);
  });

  test('D-13 历史退款行按流出记录时，关联原笔后按流入展示', () {
    final view = derive(
      evidenceWith([
        draft(
          description: '高德顺风车',
          amount: 1598,
          externalId: 'T1',
          status: TxnStatus.closed,
          row: 0,
        ),
        draft(
          description: '退款-高德顺风车订单',
          amount: 1598,
          direction: Direction.outflow,
          externalId: 'T1_a_x_1_1598',
          status: TxnStatus.refunded,
          row: 1,
        ),
      ]),
    );

    expect(view.refundLinks, hasLength(1));
    final refund = view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:1');
    expect(refund.direction, Direction.inflow);
  });

  test('D-14 支付路径把同账户同额同向的订单与支付合回一笔', () {
    final view = derive(
      fold([
        captured('raw:jd', CaptureKind.csvJd, t),
        parsed(
          'p:jd',
          'raw:jd',
          draft(
            amount: 2616,
            description: '京东平台商户',
            externalId: 'JD1',
            layer: PaymentLayer.order,
            row: 0,
          ),
        ),
        captured('raw:wx', CaptureKind.csvWechat, t),
        parsed(
          'p:wx',
          'raw:wx',
          draft(
            amount: 2616,
            description: '京东',
            externalId: 'WX1',
            layer: PaymentLayer.payment,
            row: 0,
          ),
        ),
      ]),
    );

    expect(view.paths, hasLength(1));
    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.sources, {TxnSource.marketplace, TxnSource.csv});
    expect(view.txnsOf().single.accountId, 'acct:零钱');
  });

  test('D-15 通用页面按解析出的渠道给流水补平台标签', () {
    final raw = RawCaptured(
      id: 'r-page',
      deviceId: 'dev',
      recordedAt: t,
      source: CaptureKind.page,
      payload: '支付成功',
      occurredAt: t,
      meta: const {
        'package': 'ios.manual',
        'manual': 'true',
        'sourceHint': '支付宝',
      },
    );
    final view = derive(
      fold([
        raw,
        Parsed(
          id: 'p-page',
          deviceId: 'dev',
          recordedAt: t,
          rawId: 'r-page',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '工商银行储蓄卡（5590）',
              occurredAt: t,
              amountCents: 1670,
              direction: Direction.outflow,
              counterparty: '闪购',
              description: '闪购',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 0,
              channel: 'alipay',
            ),
          ],
          issues: const [],
        ),
      ]),
    );

    expect(view.txnsOf().single.platforms, {TxnPlatform.alipay});
  });
}
