import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/payment_page.dart';

final t0 = DateTime(2026, 11, 12, 10, 30);

const _wechat = 'com.tencent.mm';
const _wechatActivity = 'com.tencent.mm.framework.app.UIPageFragmentActivity';
const _alipay = 'com.eg.android.AlipayGphone';

TxnDraft _wechatDraft({
  String account = '零钱',
  String? externalId,
  String? visitId,
  bool enrichmentOnly = false,
  String counterparty = '便利店',
  String description = '便利店',
  FlowHint flowHint = FlowHint.none,
  DateTime? at,
  bool timeExplicit = false,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at ?? t0,
  amountCents: 1200,
  direction: Direction.outflow,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flowHint: flowHint,
  rowIndex: 0,
  counterpartyExplicit: counterparty.isNotEmpty,
  layer: PaymentLayer.payment,
  channel: 'wechat',
  visitId: visitId,
  enrichmentOnly: enrichmentOnly,
  timeExplicit: timeExplicit,
);

RawCaptured _pageRaw(String id, String payload, Map<String, String> meta) =>
    RawCaptured(
      id: id,
      deviceId: 'dev',
      recordedAt: t0,
      source: CaptureKind.wechatPage,
      payload: payload,
      occurredAt: t0,
      meta: meta,
    );

Parsed _parsed(String id, String rawId, TxnDraft draft) => Parsed(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  rawId: rawId,
  parserVersion: 8,
  drafts: [draft],
  issues: const [],
);

void main() {
  test('P-30 不可见节点里的订单号用于补全', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: _wechat,
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '商户全称：便利店'],
        hiddenLines: ['交易单号', '4200001234202611121234567890'],
        visitId: 'page-1',
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.externalId, '4200001234202611121234567890');
    expect(draft.visitId, 'page-1');
    expect(draft.enrichmentOnly, isFalse);
  });

  test('P-31 不可见节点里的金额不参与实付金额', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: _wechat,
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00'],
        hiddenLines: ['订单金额 ¥ 99.00', '交易单号 420000123'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-32 详情页补充证据没有成功词也能解析出单号与付款方式', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: _alipay,
        activity: 'com.alipay.mobile.bill.ui.BillDetailActivity',
        lines: [
          '账单详情',
          '交易单号 2026111222001234567890',
          '支付时间 2026-11-12 10:28:30',
          '付款方式 花呗',
        ],
        enrichment: true,
        visitId: 'page-1',
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.externalId, '2026111222001234567890');
    expect(draft.accountHint, '花呗');
    expect(draft.occurredAt, DateTime(2026, 11, 12, 10, 28, 30));
    expect(draft.enrichmentOnly, isTrue);
  });

  test('D-30 页面补充只补字段，不新增流水', () {
    final view = derive(
      fold([
        _pageRaw('r1', '支付成功\n¥ 12.00\n商户全称：便利店', const {
          'visitId': 'page-1',
        }),
        _parsed(
          'p1',
          'r1',
          _wechatDraft(visitId: 'page-1'),
        ),
        _pageRaw('r2', '支付成功\n¥ 12.00\n交易单号 420000123', const {
          'visitId': 'page-1',
          'enrichment': 'true',
        }),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(
            account: '工商银行储蓄卡(5590)',
            externalId: '420000123',
            visitId: 'page-1',
            enrichmentOnly: true,
            counterparty: '',
            description: '微信支付页面',
          ),
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.externalId, '420000123');
    expect(view.txnsOf().single.accountId, 'acct:工商银行储蓄卡(5590)');
  });

  test('D-31 补充证据匹配到多笔同额流水时不猜', () {
    final view = derive(
      fold([
        _pageRaw('r1', '', const {}),
        _parsed('p1', 'r1', _wechatDraft()),
        _pageRaw('r2', '', const {}),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(account: '工商银行储蓄卡(5590)'),
        ),
        _pageRaw('r3', '', const {'enrichment': 'true'}),
        _parsed(
          'p3',
          'r3',
          _wechatDraft(
            account: '工商银行储蓄卡(5590)',
            externalId: '420000123',
            enrichmentOnly: true,
            counterparty: '',
            description: '微信支付页面',
          ),
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    expect(view.txnsOf().every((txn) => txn.externalId == null), isTrue);
  });

  test('D-32 补充证据不覆盖已有的单号与显式时间', () {
    final view = derive(
      fold([
        _pageRaw('r1', '', const {'visitId': 'page-1'}),
        _parsed(
          'p1',
          'r1',
          _wechatDraft(
            externalId: 'BASE-ORDER',
            visitId: 'page-1',
            timeExplicit: true,
          ),
        ),
        _pageRaw('r2', '', const {'visitId': 'page-1'}),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(
            externalId: 'OTHER-ORDER',
            visitId: 'page-1',
            enrichmentOnly: true,
            at: t0.subtract(const Duration(hours: 1)),
            timeExplicit: true,
          ),
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.externalId, 'BASE-ORDER');
    expect(txn.occurredAt, t0);
  });

  test('D-33 补充证据不把资金转移的账户改成付款方式', () {
    final view = derive(
      fold([
        _pageRaw('r1', '', const {'visitId': 'page-1'}),
        _parsed(
          'p1',
          'r1',
          _wechatDraft(
            account: '支付宝余额',
            visitId: 'page-1',
            flowHint: FlowHint.transfer,
          ),
        ),
        _pageRaw('r2', '', const {'visitId': 'page-1'}),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(
            account: '工商银行储蓄卡(5590)',
            visitId: 'page-1',
            enrichmentOnly: true,
          ),
        ),
      ]),
    );

    expect(view.txnsOf().single.accountId, 'acct:支付宝余额');
  });

  test('D-34 补充证据的显式交易时间超过一秒不匹配', () {
    final view = derive(
      fold([
        _pageRaw('r1', '', const {}),
        _parsed(
          'p1',
          'r1',
          _wechatDraft(timeExplicit: true),
        ),
        _pageRaw('r2', '', const {'enrichment': 'true'}),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(
            externalId: 'ORDER-2',
            enrichmentOnly: true,
            timeExplicit: true,
            at: t0.add(const Duration(minutes: 5)),
          ),
        ),
      ]),
    );

    expect(view.txnsOf().single.externalId, isNull);
  });

  test('D-35 补充证据的显式交易时间在一秒内匹配', () {
    final view = derive(
      fold([
        _pageRaw('r1', '', const {}),
        _parsed(
          'p1',
          'r1',
          _wechatDraft(timeExplicit: true),
        ),
        _pageRaw('r2', '', const {'enrichment': 'true'}),
        _parsed(
          'p2',
          'r2',
          _wechatDraft(
            externalId: 'ORDER-2',
            enrichmentOnly: true,
            timeExplicit: true,
            at: t0.add(const Duration(milliseconds: 500)),
          ),
        ),
      ]),
    );

    expect(view.txnsOf().single.externalId, 'ORDER-2');
  });
}
