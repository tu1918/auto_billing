import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

LedgerView viewOf(List<Op> ops) => derive(fold(ops));

List<Op> claimedCash() => [
  AccountClaimed(
    id: 'c',
    deviceId: 'dev',
    recordedAt: t0.subtract(const Duration(minutes: 1)),
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 1000,
  ),
];

WechatTransferEvent initiatedEvent({
  int amount = 100,
  String? account = '零钱',
  String rawId = 'raw:init',
  int recordedOffsetMinutes = 0,
}) => WechatTransferEvent(
  id: 'op:$rawId',
  deviceId: 'dev',
  recordedAt: t0.add(Duration(minutes: recordedOffsetMinutes)),
  eventKind: WechatTransferEventKind.initiated,
  direction: WechatTransferDirection.outgoing,
  amountCents: amount,
  counterparty: '方晶',
  occurredAt: t0,
  accountHint: account,
  sourceRawId: rawId,
  parserVersion: 1,
);

WechatTransferEvent refundEvent({
  String rawId = 'raw:refund',
  String counterparty = '方晶',
  String? account,
  int? amount,
  DateTime? recordedAt,
}) => WechatTransferEvent(
  id: 'op:$rawId',
  deviceId: 'dev',
  recordedAt: recordedAt ?? t0.add(const Duration(minutes: 60)),
  eventKind: WechatTransferEventKind.refunded,
  direction: WechatTransferDirection.outgoing,
  amountCents: amount,
  counterparty: counterparty,
  accountHint: account,
  occurredAt: t0,
  sourceRawId: rawId,
  parserVersion: 1,
);

WechatTransferEvent intentEvent({required String account, DateTime? at}) =>
    WechatTransferEvent(
      id: 'op:raw:intent',
      deviceId: 'dev',
      recordedAt: at ?? t0,
      eventKind: WechatTransferEventKind.intent,
      direction: WechatTransferDirection.outgoing,
      amountCents: 100,
      counterparty: '方晶',
      occurredAt: at ?? t0,
      accountHint: account,
      sourceRawId: 'raw:intent',
      parserVersion: 1,
    );

TxnDraft jsonOutDraft() => TxnDraft(
  accountHint: '零钱',
  occurredAt: t0,
  amountCents: 100,
  direction: Direction.outflow,
  counterparty: '方晶',
  description: '微信转账',
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: 0,
);

void main() {
  test('D-01 待确认转出计入支出与余额，并进入待确认桶', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100, account: '零钱'),
    ]);
    expect(view.txnsOf().single.status, TxnStatus.pending);
    expect(view.txnsOf().single.flow, FlowKind.expense);
    expect(view.txnsOf().single.accountId, 'acct:零钱');
    expect(view.balancesCents['acct:零钱'], 900);
    expect(view.expenseCents(DateTime(2026, 11)), 100);
    final waiting = view.wechatTransferInbox.transfers.single;
    expect(waiting.transferId, 'raw:init');
    expect(waiting.state, WechatTransferEventKind.initiated);
    expect(waiting.accountMissing, isFalse);
    expect(view.pending, isEmpty);
  });

  test('D-02 退还生成反向流水，两条都 refunded，净额为零', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100),
      refundEvent(),
    ]);
    expect(view.txnsOf(), hasLength(2));
    expect(view.txnsOf().every((t) => t.isRefunded), isTrue);
    expect(view.balancesCents['acct:零钱'], 1000);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
    expect(
      view.wechatTransferInbox.refunds.single.originalTxnId,
      'txn:wechat:raw:init:out',
    );
  });

  test('D-02b 微信转账跨月退还时，退款在观察到账的月份冲减', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100),
      refundEvent(recordedAt: DateTime(2026, 12, 3, 12)),
    ]);

    expect(view.expenseCents(DateTime(2026, 11)), 100);
    expect(view.expenseCents(DateTime(2026, 12)), -100);
    expect(view.expenseCents(DateTime(2026)), 0);
  });

  test('D-03 页面没有账户 → 不生成流水，待确认桶标记 accountMissing', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100, account: null),
    ]);
    expect(view.txnsOf(), isEmpty);
    expect(view.wechatTransferInbox.transfers.single.accountMissing, isTrue);
    expect(
      view.wechatTransferInbox.transfers.single.state,
      WechatTransferEventKind.initiated,
    );
    expect(view.pending, isEmpty);
  });

  test('D-04 对方转入页没有事件时 derive 不产生流水', () {
    final view = viewOf([
      RawCaptured(
        id: 'raw:in',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.wechatPage,
        payload: '已退还\n1.00',
        occurredAt: t0,
        meta: const {
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
      Parsed(
        id: 'p',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'raw:in',
        parserVersion: 1,
        drafts: const [],
        issues: const [],
      ),
    ]);
    expect(view.txnsOf(), isEmpty);
    expect(view.wechatTransferInbox.transfers, isEmpty);
  });

  test('D-05 同一 raw 有状态机事件时忽略旧 JSON 转出 draft', () {
    final view = viewOf([
      ...claimedCash(),
      RawCaptured(
        id: 'raw:init',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.wechatPage,
        payload: '',
        occurredAt: t0,
        meta: const {},
      ),
      Parsed(
        id: 'p',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'raw:init',
        parserVersion: 1,
        drafts: [jsonOutDraft()],
        issues: const [],
      ),
      initiatedEvent(amount: 100, account: '零钱', rawId: 'raw:init'),
    ]);
    expect(view.txnsOf().single.id, 'txn:wechat:raw:init:out');
    expect(view.balancesCents['acct:零钱'], 900);
  });

  test('D-06 意图页的账户进入账户列表但不计资产；10 分钟内发起页借用它', () {
    final view = viewOf([
      intentEvent(at: t0, account: '零钱通'),
      initiatedEvent(
        amount: 100,
        account: null,
        rawId: 'raw:init',
        recordedOffsetMinutes: 2,
      ),
    ]);
    expect(view.accounts.map((a) => a.displayName), contains('零钱通'));
    expect(
      view.accounts.firstWhere((a) => a.displayName == '零钱通').claimed,
      isFalse,
    );
    expect(view.txnsOf().single.accountId, 'acct:零钱通');
    expect(view.assetsCents, 0);
  });

  test('D-07 未匹配的退款事件留在退款桶，不生成流水', () {
    final view = viewOf([refundEvent()]);
    expect(view.txnsOf(), isEmpty);
    expect(view.wechatTransferInbox.refunded.single.sourceRawId, 'raw:refund');
  });

  test('D-08 页面与无身份通知重复终态只生成一条退款腿', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100),
      refundEvent(rawId: 'raw:refund-page'),
      refundEvent(rawId: 'raw:refund-notify', counterparty: ''),
    ]);
    expect(
      view.txnsOf().where((t) => t.direction == Direction.inflow),
      hasLength(1),
    );
    expect(view.wechatTransferInbox.refunded, isEmpty);
  });

  test('D-09 退还页写明的到账账户用于退款腿，原支出仍按出账账户', () {
    final view = viewOf([
      ...claimedCash(),
      initiatedEvent(amount: 100),
      refundEvent(amount: 100, account: '招商银行储蓄卡'),
    ]);
    final original = view.txnsOf().firstWhere(
      (txn) => txn.direction == Direction.outflow,
    );
    final refund = view.txnsOf().firstWhere(
      (txn) => txn.direction == Direction.inflow,
    );
    expect(original.accountId, 'acct:零钱');
    expect(refund.accountId, 'acct:招商银行储蓄卡');
  });
}
