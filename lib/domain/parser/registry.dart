import '../model/draft.dart';
import 'alipay_csv.dart' as alipay;
import 'csv_result.dart';
import 'pouch_csv.dart' as pouch;
import 'wechat_csv.dart' as wechat;

enum BillSource { wechatCsv, alipayCsv, pouchCsv }

const wechatParserVersion = wechat.parserVersion;
const alipayParserVersion = 1;
const pouchParserVersion = pouch.pouchParserVersion;

CsvParseResult parseBill(BillSource source, String text) => switch (source) {
  BillSource.wechatCsv => wechat.parseWechatCsv(text),
  BillSource.alipayCsv => alipay.parseAlipayCsv(text),
  BillSource.pouchCsv => pouch.parsePouchCsv(text),
};

CaptureKind captureKindOf(BillSource source) => switch (source) {
  BillSource.wechatCsv => CaptureKind.csvWechat,
  BillSource.alipayCsv => CaptureKind.csvAlipay,
  BillSource.pouchCsv => CaptureKind.csvPouch,
};
