import '../../domain/model/ledger_view.dart';
import '../../domain/parser/csv_result.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/diagnostics.dart';

/// 后处理器只看到当前解析结果、采集事件和只读账户快照。
final class RecognitionContext {
  const RecognitionContext({
    required this.event,
    required this.parsed,
    this.accounts = const [],
  });

  final CapturedEvent event;
  final CsvParseResult parsed;
  final List<Account> accounts;
}

abstract interface class RecognitionPostProcessor {
  String get id;

  int get version;

  Future<CsvParseResult> process(RecognitionContext context);
}

/// 串行执行处理器。单个模块失败只写诊断，流水继续交给后续处理器。
Future<CsvParseResult> runRecognitionPostProcessors({
  required Iterable<RecognitionPostProcessor> processors,
  required RecognitionContext context,
  Diagnostics? diagnostics,
}) async {
  var parsed = context.parsed;
  for (final processor in processors) {
    try {
      parsed = await processor.process(
        RecognitionContext(
          event: context.event,
          parsed: parsed,
          accounts: context.accounts,
        ),
      );
    } catch (error, stack) {
      diagnostics?.log(LogLevel.error, 'recognition.post_processor_failed', {
        'processor': processor.id,
        'version': processor.version,
        'eventId': context.event.id,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }
  return parsed;
}
