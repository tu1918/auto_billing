import '../../domain/parser/csv_result.dart';
import '../../domain/parser/notify.dart';
import '../../domain/parser/sms.dart';
import '../../ports/billing_watcher.dart';

/// 每个采集来源的解析函数。按来源绑定解析器，避免在 use case 里按 kind 分支。
CsvParseResult parseNotifyEvent(CapturedEvent event) =>
    parseNotify(event.kind, event.payload, recordedAt: event.occurredAt);

CsvParseResult parseSmsEvent(CapturedEvent event) =>
    parseBankSms(event.payload, recordedAt: event.occurredAt);
