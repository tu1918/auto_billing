import '../../domain/recognition/recognition_result.dart';
import '../../ports/billing_watcher.dart';

final class RecognitionRequest {
  const RecognitionRequest({required this.event});

  final CapturedEvent event;
}

abstract interface class CaptureRecognizer {
  String get id;
  int get version;
  bool supports(CapturedEvent event);
  Future<RecognitionResult> recognize(RecognitionRequest request);
}

final class RecognizedEvent {
  const RecognizedEvent({
    required this.recognizerId,
    required this.parserVersion,
    required this.result,
  });

  final String recognizerId;
  final int parserVersion;
  final RecognitionResult result;
}
