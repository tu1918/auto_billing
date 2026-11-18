import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/time_window.dart';
import 'package:flowledger/domain/rules/dedupe.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

Txn txn({
  required String id,
  String account = '零钱',
  required int amount,
  Direction direction = Direction.outflow,
  DateTime? at,
  required TxnSource source,
  String? externalId,
  String counterparty = '',
  String description = '',
  TxnStatus status = TxnStatus.ok,
  Set<TxnPlatform> platforms = const {},
  String? rawId,
  bool accountInferred = false,
  String? channel,
  TimeWindow? timeWindow,
}) => Txn(
  id: id,
  accountId: 'acct:$account',
  occurredAt: at ?? t0,
  timeWindow: timeWindow,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: status,
  flow: FlowKind.expense,
  sources: {source},
  platforms: platforms,
  groupId: null,
  rawId: rawId ?? 'raw:$id',
  rowIndex: 0,
  accountInferred: accountInferred,
  channel: channel,
);

void main() {
  test('U-01 通知与账单同笔合并，来源并集', () {
    final merged = mergeTxns([
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 3)),
        source: TxnSource.csv,
        externalId: '4200001234567890',
        counterparty: '便利店',
      ),
      txn(id: 'n1', amount: 1200, at: t0, source: TxnSource.notify),
    ]);
    expect(merged.txns, hasLength(1));
    expect(merged.txns.single.id, 'n1');
    expect(merged.txns.single.externalId, '4200001234567890');
    expect(merged.txns.single.sources, {TxnSource.csv, TxnSource.notify});
  });

  test('U-02 金额不同不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, source: TxnSource.notify),
      txn(id: 'c1', amount: 1201, source: TxnSource.csv),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-03 超出时间窗口不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, at: t0, source: TxnSource.notify),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 11)),
        source: TxnSource.csv,
      ),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-04 不同账户不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', account: '零钱', amount: 1200, source: TxnSource.notify),
      txn(
        id: 'c1',
        account: '招商银行储蓄卡(1234)',
        amount: 1200,
        source: TxnSource.csv,
      ),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-05 方向相反不合并', () {
    final merged = mergeTxns([
      txn(
        id: 'n1',
        amount: 1200,
        direction: Direction.outflow,
        source: TxnSource.notify,
      ),
      txn(
        id: 'c1',
        amount: 1200,
        direction: Direction.inflow,
        source: TxnSource.csv,
      ),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-06 平台订单明细并入支付渠道账单', () {
    final merged = mergeTxns([
      txn(id: 'jd1', amount: 1200, at: t0, source: TxnSource.marketplace),
      txn(
        id: 'wx1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
      ),
    ]);

    expect(merged.txns, hasLength(1));
    expect(merged.txns.single.id, 'jd1');
    expect(merged.txns.single.sources, {TxnSource.csv, TxnSource.marketplace});
  });

  test('U-20 页面 + 通知合并为一笔，来源并集', () {
    final outcome = mergeTxns([
      txn(id: 'page-1', amount: 1200, at: t0, source: TxnSource.page),
      txn(id: 'notify-1', amount: 1200, at: t0, source: TxnSource.notify),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(outcome.txns.single.sources, {TxnSource.page, TxnSource.notify});
    expect(outcome.pending, isEmpty);
  });

  test('U-20b 页面与账单同额不同单号只算一笔，保留账单单号', () {
    final outcome = mergeTxns([
      txn(
        id: 'p1',
        amount: 1200,
        at: t0,
        source: TxnSource.page,
        externalId: 'ORDER-1',
        platforms: {TxnPlatform.wechat},
        channel: 'wechat',
        counterparty: '便利店',
        description: '微信支付页面',
      ),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.csv,
        externalId: 'TXN-1',
        platforms: {TxnPlatform.wechat},
        channel: 'wechat',
        counterparty: '便利店',
        description: '便利店',
      ),
    ], provenance: const {
      'c1': DraftProvenance(descriptionExplicit: true),
    });

    expect(outcome.txns, hasLength(1));
    final merged = outcome.txns.single;
    expect(merged.sources, {TxnSource.page, TxnSource.csv});
    expect(merged.externalId, 'TXN-1');
    expect(merged.description, '便利店');
    expect(outcome.pending, isEmpty);
  });

  test('U-20c 两条真实同额页面支付各有单号，不合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'p1',
        amount: 1200,
        at: t0,
        source: TxnSource.page,
        externalId: 'ORDER-1',
        platforms: {TxnPlatform.wechat},
        channel: 'wechat',
      ),
      txn(
        id: 'p2',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.page,
        externalId: 'ORDER-2',
        platforms: {TxnPlatform.wechat},
        channel: 'wechat',
      ),
    ]);

    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-20d 页面与账单平台或渠道不一致时不合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'p1',
        amount: 1200,
        at: t0,
        source: TxnSource.page,
        externalId: 'ORDER-1',
        platforms: {TxnPlatform.wechat},
        channel: 'wechat',
      ),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.csv,
        externalId: 'TXN-1',
        platforms: {TxnPlatform.alipay},
        channel: 'alipay',
      ),
    ]);

    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-30 带保留目标的人工合并可以跨时间窗', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'm1',
          amount: 1200,
          at: t0.add(const Duration(hours: 20)),
          source: TxnSource.manual,
        ),
        txn(id: 'c1', amount: 1200, at: t0, source: TxnSource.csv),
      ],
      decisions: const [
        MergeDecision(txnIds: ['m1', 'c1'], merged: true, keepTxnId: 'm1'),
      ],
    );

    expect(outcome.txns, hasLength(1));
    expect(outcome.txns.single.id, 'm1');
    expect(outcome.txns.single.sources, {TxnSource.manual, TxnSource.csv});
  });

  test('U-21 页面 + 通知 + 短信合并为一笔', () {
    final outcome = mergeTxns([
      txn(id: 'page-1', amount: 1200, at: t0, source: TxnSource.page),
      txn(
        id: 'notify-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.notify,
      ),
      txn(
        id: 'sms-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.sms,
      ),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(outcome.txns.single.sources, {
      TxnSource.page,
      TxnSource.notify,
      TxnSource.sms,
    });
    expect(outcome.pending, isEmpty);
  });

  test('U-22 两条通知 + 一条页面同额不塌缩', () {
    final outcome = mergeTxns([
      txn(id: 'notify-1', amount: 1200, at: t0, source: TxnSource.notify),
      txn(
        id: 'notify-2',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.notify,
      ),
      txn(
        id: 'page-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.page,
      ),
    ]);
    expect(outcome.txns, hasLength(3));
    expect(outcome.pending, hasLength(1));
    final pending = outcome.pending.single;
    expect(pending.kind, PendingKind.mergeCandidate);
    expect(
      pending.candidateTxnIds,
      containsAll(<String>['notify-1', 'notify-2', 'page-1']),
    );
  });

  test('U-23 显式商户冲突不合并', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'page-1',
          amount: 1200,
          at: t0,
          source: TxnSource.page,
          counterparty: '便利店',
        ),
        txn(
          id: 'notify-1',
          amount: 1200,
          at: t0.add(const Duration(milliseconds: 500)),
          source: TxnSource.notify,
          counterparty: '咖啡店',
        ),
      ],
      provenance: const {
        'page-1': DraftProvenance(
          timeExplicit: true,
          counterpartyExplicit: true,
        ),
        'notify-1': DraftProvenance(
          timeExplicit: true,
          counterpartyExplicit: true,
        ),
      },
    );
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, hasLength(1));
    expect(outcome.pending.single.kind, PendingKind.mergeCandidate);
  });

  test('U-24 强键跨窗口合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'n1',
        amount: 1200,
        at: t0,
        source: TxnSource.notify,
        externalId: 'wx-1',
      ),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(days: 1)),
        source: TxnSource.csv,
        externalId: 'wx-1',
      ),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(outcome.pending, isEmpty);
  });

  test('U-29 显式交易时间相差超过一秒不合并', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'p1',
          amount: 1200,
          at: t0,
          source: TxnSource.page,
          counterparty: '便利店',
        ),
        txn(
          id: 'p2',
          amount: 1200,
          at: t0.add(const Duration(minutes: 5)),
          source: TxnSource.page,
          counterparty: '便利店',
        ),
      ],
      provenance: const {
        'p1': DraftProvenance(timeExplicit: true, counterpartyExplicit: true),
        'p2': DraftProvenance(timeExplicit: true, counterpartyExplicit: true),
      },
    );
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-30 显式交易时间相差一秒内合并', () {
    final outcome = mergeTxns(
      [
        txn(id: 'p1', amount: 1200, at: t0, source: TxnSource.page),
        txn(
          id: 'n1',
          amount: 1200,
          at: t0.add(const Duration(milliseconds: 500)),
          source: TxnSource.notify,
        ),
      ],
      provenance: const {
        'p1': DraftProvenance(timeExplicit: true),
        'n1': DraftProvenance(timeExplicit: true),
      },
    );
    expect(outcome.txns, hasLength(1));
  });

  test('U-25 来源顺序不影响结果', () {
    List<Txn> inputs() => [
      txn(id: 'notify-1', amount: 1200, at: t0, source: TxnSource.notify),
      txn(
        id: 'page-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 2)),
        source: TxnSource.page,
      ),
    ];

    final forward = mergeTxns(inputs());
    final backward = mergeTxns(inputs().reversed.toList());
    expect(forward.txns.single.id, 'notify-1');
    expect(backward.txns.single.id, forward.txns.single.id);
    expect(backward.txns.single.sources, forward.txns.single.sources);
  });

  test('U-26 金额冲突不合并', () {
    final outcome = mergeTxns([
      txn(id: 'n1', amount: 1200, source: TxnSource.notify),
      txn(id: 'p1', amount: 1300, source: TxnSource.page),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-27 显式时间优先于推断时间', () {
    final outcome = mergeTxns(
      [
        txn(id: 'notify-1', amount: 1200, at: t0, source: TxnSource.notify),
        txn(
          id: 'page-1',
          amount: 1200,
          at: t0.add(const Duration(minutes: 2)),
          source: TxnSource.page,
          counterparty: '咖啡店',
        ),
      ],
      provenance: const {
        'page-1': DraftProvenance(
          timeExplicit: true,
          counterpartyExplicit: true,
        ),
      },
    );
    final merged = outcome.txns.single;
    expect(merged.id, 'notify-1');
    expect(merged.occurredAt, t0.add(const Duration(minutes: 2)));
    expect(merged.counterparty, '咖啡店');
  });

  test('U-28 合并状态、描述、单号按优先顺序取', () {
    final outcome = mergeTxns([
      txn(
        id: 'notify-1',
        amount: 1200,
        at: t0,
        source: TxnSource.notify,
        platforms: const {TxnPlatform.bank},
      ),
      txn(
        id: 'csv-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
        description: '咖啡',
        externalId: 'wx-1',
        status: TxnStatus.refunded,
        platforms: const {TxnPlatform.wechat},
      ),
    ]);
    final merged = outcome.txns.single;
    expect(merged.description, '咖啡');
    expect(merged.externalId, 'wx-1');
    expect(merged.status, TxnStatus.refunded);
    expect(merged.platforms, {TxnPlatform.bank, TxnPlatform.wechat});
  });

  test('U-29 强键金额冲突标为疑似同一笔', () {
    final outcome = mergeTxns([
      txn(
        id: 'n1',
        amount: 1200,
        at: t0,
        source: TxnSource.notify,
        externalId: 'wx-1',
      ),
      txn(
        id: 'c1',
        amount: 1300,
        at: t0.add(const Duration(days: 1)),
        source: TxnSource.csv,
        externalId: 'wx-1',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending.single.kind, PendingKind.mergeCandidate);
    expect(
      outcome.pending.single.candidateTxnIds,
      containsAll(<String>['n1', 'c1']),
    );
  });

  test('U-30 不同单号的账单与小荷包明细按弱键合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'csv-1',
        amount: 1200,
        at: t0,
        source: TxnSource.csv,
        externalId: 'M1',
      ),
      txn(
        id: 'pouch-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.pouch,
        externalId: 'P2',
      ),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(outcome.txns.single.sources, {TxnSource.csv, TxnSource.pouch});
    expect(outcome.pending, isEmpty);
  });

  test('U-31 不同单号的同来源账单流水不合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'csv-1',
        amount: 1200,
        at: t0,
        source: TxnSource.csv,
        externalId: 'M1',
      ),
      txn(
        id: 'csv-2',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
        externalId: 'M2',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-32 不同单号的京东订单与微信账单按弱键合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'jd-1',
        amount: 1200,
        at: t0,
        source: TxnSource.marketplace,
        externalId: 'JD-1',
      ),
      txn(
        id: 'csv-1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
        externalId: 'WX-1',
      ),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(
      outcome.txns.single.sources,
      {TxnSource.marketplace, TxnSource.csv},
    );
    expect(outcome.pending, isEmpty);
  });

  test('U-32b 京东订单与不同账户的微信账单不合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'jd-1',
        account: '京东白条',
        amount: 1200,
        at: t0,
        source: TxnSource.marketplace,
        externalId: 'JD-1',
      ),
      txn(
        id: 'csv-1',
        account: '零钱',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
        externalId: 'WX-1',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
  });

  test('U-33 合并描述优先取账单原文', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'notify-1',
          amount: 1200,
          at: t0,
          source: TxnSource.notify,
          description: '微信支付通知',
        ),
        txn(
          id: 'csv-1',
          amount: 1200,
          at: t0.add(const Duration(minutes: 1)),
          source: TxnSource.csv,
          description: '便利店',
        ),
      ],
      provenance: const {
        'notify-1': DraftProvenance(),
        'csv-1': DraftProvenance(descriptionExplicit: true),
      },
    );
    expect(outcome.txns.single.id, 'notify-1');
    expect(outcome.txns.single.description, '便利店');
    expect(outcome.survivorOf, {'notify-1': 'notify-1', 'csv-1': 'notify-1'});
  });

  test('U-34 同单号的两次页面读取合并为一笔', () {
    final outcome = mergeTxns([
      txn(
        id: 'page-1',
        amount: 1200,
        at: t0,
        source: TxnSource.page,
        externalId: '4200001234567890',
      ),
      txn(
        id: 'page-2',
        amount: 1200,
        at: t0.add(const Duration(seconds: 4)),
        source: TxnSource.page,
        externalId: '4200001234567890',
      ),
    ]);
    expect(outcome.txns, hasLength(1));
    expect(outcome.txns.single.id, 'page-1');
    expect(outcome.pending, isEmpty);
  });

  test('U-35 同一行的转账双腿不产生疑似同一笔', () {
    final outcome = mergeTxns([
      txn(
        id: 'csv-1',
        account: '零钱',
        amount: 1200,
        at: t0,
        source: TxnSource.csv,
        externalId: '1000000001',
        rawId: 'raw:batch-wechat',
      ),
      txn(
        id: 'csv-2',
        account: '零钱通',
        amount: 1200,
        direction: Direction.inflow,
        at: t0,
        source: TxnSource.csv,
        externalId: '1000000001',
        rawId: 'raw:batch-wechat',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-36 主账单与小荷包明细的转账两侧不报疑似同一笔', () {
    final outcome = mergeTxns([
      txn(
        id: 'csv-1',
        account: '支付宝余额',
        amount: 1200,
        at: t0,
        source: TxnSource.csv,
        externalId: 'T1',
      ),
      txn(
        id: 'pouch-1',
        account: '小荷包',
        amount: 1200,
        direction: Direction.inflow,
        at: t0,
        source: TxnSource.pouch,
        externalId: 'T1',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-37 同单号同方向不同账户仍要人工确认', () {
    final outcome = mergeTxns([
      txn(
        id: 'csv-1',
        account: '零钱',
        amount: 1200,
        at: t0,
        source: TxnSource.csv,
        externalId: 'T1',
      ),
      txn(
        id: 'pouch-1',
        account: '小荷包',
        amount: 1200,
        at: t0,
        source: TxnSource.pouch,
        externalId: 'T1',
      ),
    ]);
    expect(outcome.txns, hasLength(2));
    expect(outcome.pending.single.kind, PendingKind.mergeCandidate);
  });

  test('U-38 结果页与详情页在同一秒读到同一次支付时自动合并', () {
    final outcome = mergeTxns([
      txn(
        id: 'page-1',
        amount: 1500,
        at: t0.add(const Duration(seconds: 3)),
        source: TxnSource.page,
        externalId: '2026111023001496371436247382',
        counterparty: '南京麒麟创智生活服务有限公司',
      ),
      txn(
        id: 'page-2',
        amount: 1500,
        at: t0,
        source: TxnSource.page,
        counterparty: '南京麒麟创智生活服务有限公司',
      ),
    ]);

    expect(outcome.txns, hasLength(1));
    expect(outcome.pending, isEmpty);
    expect(outcome.txns.single.sources, {TxnSource.page});
  });

  test('U-39 同额页面读取相隔几分钟时仍交给用户确认', () {
    final outcome = mergeTxns([
      txn(
        id: 'page-1',
        amount: 1500,
        at: t0,
        source: TxnSource.page,
        externalId: '2026111023001496371436247382',
      ),
      txn(
        id: 'page-2',
        amount: 1500,
        at: t0.add(const Duration(minutes: 5)),
        source: TxnSource.page,
      ),
    ]);

    expect(outcome.txns, hasLength(2));
    expect(
      outcome.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      hasLength(1),
    );
  });

  test('U-40 推断账户的通知并入显式账户的账单，账户取账单', () {
    final outcome = mergeTxns([
      txn(
        id: 'n1',
        account: '零钱',
        accountInferred: true,
        amount: 1300,
        at: t0.add(const Duration(seconds: 1)),
        source: TxnSource.notify,
      ),
      txn(
        id: 'c1',
        account: '工商银行储蓄卡(5590)',
        amount: 1300,
        at: t0.add(const Duration(seconds: 2)),
        source: TxnSource.csv,
        externalId: '4200003241202611170899186788',
      ),
    ]);

    expect(outcome.txns, hasLength(1));
    final merged = outcome.txns.single;
    expect(merged.accountId, 'acct:工商银行储蓄卡(5590)');
    expect(merged.accountInferred, isFalse);
    expect(merged.sources, {TxnSource.notify, TxnSource.csv});
  });

  test('U-41 显式账户不同的账单不并入同一组', () {
    final outcome = mergeTxns([
      txn(
        id: 'n1',
        account: '零钱',
        accountInferred: true,
        amount: 1300,
        at: t0,
        source: TxnSource.notify,
      ),
      txn(
        id: 'c1',
        account: '工商银行储蓄卡(5590)',
        amount: 1300,
        at: t0.add(const Duration(seconds: 1)),
        source: TxnSource.csv,
        externalId: 'A1',
      ),
      txn(
        id: 'c2',
        account: '支付宝余额',
        amount: 1300,
        at: t0.add(const Duration(seconds: 2)),
        source: TxnSource.csv,
        externalId: 'A2',
      ),
    ]);

    expect(outcome.txns, hasLength(2));
    expect(
      outcome.txns.map((item) => item.accountId),
      containsAll(<String>['acct:工商银行储蓄卡(5590)', 'acct:支付宝余额']),
    );
  });

  test('U-42 微信转账收款页与账单相差几秒仍合并', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'page-1',
          amount: 100,
          direction: Direction.inflow,
          at: t0,
          source: TxnSource.page,
          description: '微信转账',
        ),
        txn(
          id: 'csv-1',
          amount: 100,
          direction: Direction.inflow,
          at: t0.add(const Duration(seconds: 8)),
          source: TxnSource.csv,
          description: '转账备注:微信转账',
          externalId: '1000050001202611140323898665041',
        ),
      ],
      provenance: const {
        'page-1': DraftProvenance(timeExplicit: true),
        'csv-1': DraftProvenance(timeExplicit: true),
      },
    );

    expect(outcome.txns, hasLength(1));
    expect(
      outcome.txns.single.sources,
      {TxnSource.page, TxnSource.csv},
    );
  });

  test('U-43 普通支付页与账单相差几秒仍视为两笔', () {
    final outcome = mergeTxns(
      [
        txn(
          id: 'page-1',
          amount: 100,
          at: t0,
          source: TxnSource.page,
          description: '外卖',
        ),
        txn(
          id: 'csv-1',
          amount: 100,
          at: t0.add(const Duration(seconds: 8)),
          source: TxnSource.csv,
          description: '外卖',
          externalId: 'WX-1',
        ),
      ],
      provenance: const {
        'page-1': DraftProvenance(timeExplicit: true),
        'csv-1': DraftProvenance(timeExplicit: true),
      },
    );

    expect(outcome.txns, hasLength(2));
  });

  test('U-30 两份账单同额但时间都是点且相隔两个月，不合并也不报候选', () {
    final outcome = mergeTxns([
      txn(
        id: 'c1',
        amount: 5000,
        at: DateTime(2026, 8, 17, 14, 52),
        source: TxnSource.csv,
        timeWindow: TimeWindow.point(DateTime(2026, 8, 17, 14, 52)),
      ),
      txn(
        id: 'c2',
        amount: 5000,
        at: DateTime(2026, 9, 16, 19, 14),
        source: TxnSource.csv,
        timeWindow: TimeWindow.point(DateTime(2026, 9, 16, 19, 14)),
      ),
    ]);

    expect(outcome.txns, hasLength(2));
    expect(outcome.pending, isEmpty);
  });

  test('U-31 成功页采集区间只覆盖采集之前，覆盖不到之后发生的交易', () {
    final capture = DateTime(2026, 11, 5, 12, 0, 30);
    final pageWindow = TimeWindow(capture.subtract(captureLag), capture);

    final merged = mergeTxns([
      txn(
        id: 'page-1',
        amount: 1200,
        at: capture,
        source: TxnSource.page,
        timeWindow: pageWindow,
      ),
      txn(
        id: 'csv-1',
        amount: 1200,
        at: capture.subtract(const Duration(minutes: 2)),
        source: TxnSource.csv,
        timeWindow: TimeWindow.point(
          capture.subtract(const Duration(minutes: 2)),
        ),
      ),
    ]);
    expect(merged.txns, hasLength(1));
    expect(merged.txns.single.occurredAt, capture.subtract(const Duration(minutes: 2)));

    final after = mergeTxns([
      txn(
        id: 'page-1',
        amount: 1200,
        at: capture,
        source: TxnSource.page,
        timeWindow: pageWindow,
      ),
      txn(
        id: 'csv-1',
        amount: 1200,
        at: capture.add(const Duration(minutes: 2)),
        source: TxnSource.csv,
        timeWindow: TimeWindow.point(
          capture.add(const Duration(minutes: 2)),
        ),
      ),
    ]);
    expect(after.txns, hasLength(2));
  });
}
