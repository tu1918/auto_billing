import '../../domain/model/draft.dart';
import '../../domain/parser/csv_result.dart';
import 'capture_recognizer.dart';

final class RecognitionRegistry {
  RecognitionRegistry(List<CaptureRecognizer> recognizers)
    : _recognizers = List.unmodifiable(recognizers);

  final List<CaptureRecognizer> _recognizers;

  Future<RecognizedEvent> recognize(RecognitionRequest request) async {
    for (final recognizer in _recognizers) {
      if (!recognizer.supports(request.event)) continue;
      return RecognizedEvent(
        recognizerId: recognizer.id,
        parserVersion: recognizer.version,
        result: await recognizer.recognize(request),
      );
    }
    return RecognizedEvent(
      recognizerId: 'unavailable',
      parserVersion: 0,
      result: CsvParseResult(
        issues: [
          ParseIssue(
            rowIndex: 0,
            field: '识别',
            message: '没有可用的识别器：${request.event.kind.name}',
          ),
        ],
      ),
    );
  }
}
