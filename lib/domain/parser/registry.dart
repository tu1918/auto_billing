import '../model/draft.dart';
import '../model/op.dart';
import 'alipay_csv.dart' as alipay;
import 'csv_result.dart';
import 'wechat_csv.dart' as wechat;

enum BillSource { wechatCsv, alipayCsv }

const wechatParserVersion = wechat.parserVersion;
const alipayParserVersion = 1;

CsvParseResult parseBill(BillSource source, String text) => switch (source) {
      BillSource.wechatCsv => wechat.parseWechatCsv(text),
      BillSource.alipayCsv => alipay.parseAlipayCsv(text),
    };

CaptureKind captureKindOf(BillSource source) => switch (source) {
      BillSource.wechatCsv => CaptureKind.csvWechat,
      BillSource.alipayCsv => CaptureKind.csvAlipay,
    };
