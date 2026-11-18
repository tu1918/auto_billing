import '../../core/money.dart';
import '../model/draft.dart';
import '../model/time_window.dart';
import 'csv_result.dart';

const smsParserVersion = 1;

const _banks = [
  '招商银行',
  '工商银行',
  '建设银行',
  '中国银行',
  '农业银行',
  '交通银行',
  '中信银行',
  '浦发银行',
  '民生银行',
  '兴业银行',
  '平安银行',
  '光大银行',
  '广发银行',
  '华夏银行',
  '邮储银行',
  '邮政储蓄银行',
];

final _header = RegExp(r'【(.+?)】');
final _tail = RegExp(r'(?:账户|尾号|卡号)\s*(\d{4})');
final _dateTime = RegExp(r'(\d{1,2})月(\d{1,2})日\s*(\d{1,2}):(\d{2})');
final _amount = RegExp(r'([0-9,]+(?:\.[0-9]{1,2})?)\s*元');
final _balance = RegExp(r'余额\s*([0-9,]+(?:\.[0-9]{1,2})?)\s*元');

const _outflowWords = ['支付', '消费', '支出', '转出', '扣款', '取现', '还款'];
const _inflowWords = ['收入', '存入', '入账', '转入', '打款', '工资', '到账'];

DateTime _inferTime(DateTime recordedAt, RegExpMatch match) {
  final month = int.parse(match.group(1)!);
  final day = int.parse(match.group(2)!);
  final hour = int.parse(match.group(3)!);
  final minute = int.parse(match.group(4)!);
  final guess = DateTime(recordedAt.year, month, day, hour, minute);
  if (guess.difference(recordedAt) > const Duration(days: 1)) {
    return DateTime(recordedAt.year - 1, month, day, hour, minute);
  }
  return guess;
}

CsvParseResult parseBankSms(String payload, {required DateTime recordedAt}) {
  final header = _header.firstMatch(payload)?.group(1);
  final bank = header == null
      ? null
      : _banks.where((name) => header.contains(name)).firstOrNull;
  if (bank == null) {
    return const CsvParseResult();
  }

  final timeMatch = _dateTime.firstMatch(payload);
  final balanceMatch = _balance.firstMatch(payload);
  final occurredAt = timeMatch == null ? recordedAt : _inferTime(recordedAt, timeMatch);

  final withoutBalance = balanceMatch == null
      ? payload
      : payload.replaceFirst(balanceMatch.group(0)!, '');
  final amountMatch = _amount.firstMatch(withoutBalance);
  final amount = amountMatch == null ? null : Money.tryParse(amountMatch.group(1)!);

  if (amount == null) {
    return const CsvParseResult();
  }

  final isInflow = _inflowWords.any(withoutBalance.contains);
  final isOutflow = _outflowWords.any(withoutBalance.contains);
  if (!isInflow && !isOutflow) {
    return const CsvParseResult();
  }

  final tail = _tail.firstMatch(payload)?.group(1);
  final accountHint = tail == null ? '$bank储蓄卡' : '$bank储蓄卡($tail)';
  final balance = balanceMatch == null
      ? null
      : Money.tryParse(balanceMatch.group(1)!)?.cents;

  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: occurredAt,
        amountCents: amount.abs().cents,
        direction: isInflow && !isOutflow ? Direction.inflow : Direction.outflow,
        counterparty: '',
        description: '银行短信',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
        // 短信里的「11月06日12:30」只精确到分钟，往后留一分钟；
        // 没有时间就只能用到达时刻，钱已经在到达前扣掉。
        timeExplicit: timeMatch != null,
        timeWindow: timeMatch != null
            ? TimeWindow(occurredAt, occurredAt.add(const Duration(minutes: 1)))
            : TimeWindow(recordedAt.subtract(arrivalLag), recordedAt),
        counterpartyExplicit: false,
      ),
    ],
    balanceCents: balance,
  );
}
