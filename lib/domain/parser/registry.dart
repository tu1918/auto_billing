import '../model/bill_password.dart';
import '../model/draft.dart';
import 'alipay_csv.dart' as alipay;
import 'csv_result.dart';
import 'douyin_pdf.dart' as douyin;
import 'jd_csv.dart' as jd;
import 'meituan_csv.dart' as meituan;
import 'pouch_csv.dart' as pouch;
import 'wechat_csv.dart' as wechat;

enum BillSource { wechatCsv, alipayCsv, pouchCsv, jdCsv, meituanCsv, douyinPdf }

const wechatParserVersion = wechat.parserVersion;
const alipayParserVersion = 2;
const pouchParserVersion = pouch.pouchParserVersion;
const jdParserVersion = jd.jdParserVersion;
const meituanParserVersion = meituan.meituanParserVersion;
const douyinParserVersion = douyin.douyinParserVersion;

CsvParseResult parseBill(BillSource source, String text) => switch (source) {
  BillSource.wechatCsv => wechat.parseWechatCsv(text),
  BillSource.alipayCsv => alipay.parseAlipayCsv(text),
  BillSource.pouchCsv => pouch.parsePouchCsv(text),
  BillSource.jdCsv => jd.parseJdCsv(text),
  BillSource.meituanCsv => meituan.parseMeituanCsv(text),
  BillSource.douyinPdf => douyin.parseDouyinPdf(text),
};

CaptureKind captureKindOf(BillSource source) => switch (source) {
  BillSource.wechatCsv => CaptureKind.csvWechat,
  BillSource.alipayCsv => CaptureKind.csvAlipay,
  BillSource.pouchCsv => CaptureKind.csvPouch,
  BillSource.jdCsv => CaptureKind.csvJd,
  BillSource.meituanCsv => CaptureKind.csvMeituan,
  BillSource.douyinPdf => CaptureKind.csvDouyin,
};

String billSourceLabel(BillSource source) => switch (source) {
  BillSource.wechatCsv => '微信',
  BillSource.alipayCsv => '支付宝',
  BillSource.pouchCsv => '小荷包',
  BillSource.jdCsv => '京东',
  BillSource.meituanCsv => '美团',
  BillSource.douyinPdf => '抖音',
};

/// 账单来源对应的解压码桶：平台的码只在自己平台里试。
BillPasswordPlatform billPasswordPlatformOf(BillSource source) =>
    switch (source) {
      BillSource.wechatCsv => BillPasswordPlatform.wechat,
      BillSource.alipayCsv => BillPasswordPlatform.alipay,
      BillSource.pouchCsv => BillPasswordPlatform.pouch,
      BillSource.jdCsv => BillPasswordPlatform.jd,
      BillSource.meituanCsv => BillPasswordPlatform.meituan,
      BillSource.douyinPdf => BillPasswordPlatform.douyin,
    };
