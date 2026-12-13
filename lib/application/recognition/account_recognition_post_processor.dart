import '../../domain/model/draft.dart';
import '../../domain/model/payment_method.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/rules/account_name_matcher.dart';
import '../../ports/diagnostics.dart';
import 'recognition_post_processor.dart';

/// 可选账户模块的后处理器：只规范付款方式和流水里的账户提示，不创建账户。
final class AccountRecognitionPostProcessor
    implements RecognitionPostProcessor {
  const AccountRecognitionPostProcessor({this.diagnostics});

  final Diagnostics? diagnostics;

  @override
  String get id => 'account_attribution';

  @override
  int get version => 1;

  @override
  Future<CsvParseResult> process(RecognitionContext context) async {
    final matcher = AccountNameMatcher(context.accounts);
    if (matcher.isEmpty) return context.parsed;

    var result = context.parsed;
    final observation = result.paymentMethod;
    if (observation != null) {
      final match = matcher.match(
        '${context.event.payload}\n${observation.method}',
      );
      if (match != null && match.accountHint != observation.method) {
        result = _replace(
          result,
          paymentMethod: PaymentMethodObservation(
            platform: observation.platform,
            method: match.accountHint,
            occurredAt: observation.occurredAt,
            packageName: observation.packageName,
            activity: observation.activity,
          ),
        );
        diagnostics?.log(LogLevel.info, 'capture.payment_account_matched', {
          'eventId': context.event.id,
          'platform': observation.platform.name,
          'raw': observation.method,
          'account': match.name,
        });
      }
    }

    if (result.drafts.isEmpty || !_isPageEvent(context.event.kind)) {
      return result;
    }

    var changed = false;
    final drafts = <TxnDraft>[];
    for (final draft in result.drafts) {
      if (draft.enrichmentOnly) {
        drafts.add(draft);
        continue;
      }
      final match =
          matcher.match(draft.accountHint) ??
          (draft.accountInferred ? matcher.match(context.event.payload) : null);
      if (match == null || match.accountHint == draft.accountHint) {
        drafts.add(draft);
        continue;
      }
      drafts.add(
        draft.copyWith(accountHint: match.accountHint, accountInferred: false),
      );
      changed = true;
      diagnostics?.log(LogLevel.info, 'capture.page_account_matched', {
        'eventId': context.event.id,
        'raw': draft.accountHint,
        'account': match.name,
        'accountHint': match.accountHint,
      });
    }
    return changed ? _replace(result, drafts: drafts) : result;
  }

  static bool _isPageEvent(CaptureKind kind) =>
      kind == CaptureKind.wechatPage ||
      kind == CaptureKind.alipayPage ||
      kind == CaptureKind.page;

  static CsvParseResult _replace(
    CsvParseResult source, {
    List<TxnDraft>? drafts,
    PaymentMethodObservation? paymentMethod,
  }) => CsvParseResult(
    drafts: drafts ?? source.drafts,
    issues: source.issues,
    headerColumns: source.headerColumns,
    balanceCents: source.balanceCents,
    verified: source.verified,
    wechatTransfer: source.wechatTransfer,
    paymentMethod: paymentMethod ?? source.paymentMethod,
    paymentOutcome: source.paymentOutcome,
  );
}
