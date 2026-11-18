import 'op.dart';

/// 证据层：原始捕获、解析结果、用户决定。只追加，不可变。
final class Evidence {
  const Evidence({
    required this.raws,
    required this.parsedByRaw,
    required this.decisions,
    required this.batches,
    required this.seen,
  });

  factory Evidence.empty() => const Evidence(
        raws: {},
        parsedByRaw: {},
        decisions: [],
        batches: [],
        seen: {},
      );

  final Map<String, RawCaptured> raws;

  /// 每个 raw 只保留 parserVersion 最高的那一份。
  final Map<String, Parsed> parsedByRaw;

  /// 用户决定，保持到达顺序。
  final List<Op> decisions;

  final List<ImportBatchRecorded> batches;

  final Set<String> seen;

  Evidence apply(Op op) {
    if (seen.contains(op.id)) return this;
    final nextSeen = {...seen, op.id};

    switch (op) {
      case RawCaptured():
        return Evidence(
          raws: {...raws, op.id: op},
          parsedByRaw: parsedByRaw,
          decisions: decisions,
          batches: batches,
          seen: nextSeen,
        );
      case RawPurged(:final rawId, :final payloadHash):
        final raw = raws[rawId];
        return Evidence(
          raws: raw == null || raw.purged
              ? raws
              : {
                  ...raws,
                  rawId: raw.copyWith(
                    payload: '',
                    meta: const {},
                    purged: true,
                    payloadHash: payloadHash,
                  ),
                },
          parsedByRaw: parsedByRaw,
          decisions: decisions,
          batches: batches,
          seen: nextSeen,
        );
      case Parsed():
        final existing = parsedByRaw[op.rawId];
        if (existing != null && existing.parserVersion >= op.parserVersion) {
          return Evidence(
            raws: raws,
            parsedByRaw: parsedByRaw,
            decisions: decisions,
            batches: batches,
            seen: nextSeen,
          );
        }
        return Evidence(
          raws: raws,
          parsedByRaw: {...parsedByRaw, op.rawId: op},
          decisions: decisions,
          batches: batches,
          seen: nextSeen,
        );
      case ImportBatchRecorded():
        return Evidence(
          raws: raws,
          parsedByRaw: parsedByRaw,
          decisions: decisions,
          batches: [...batches, op],
          seen: nextSeen,
        );
      default:
        return Evidence(
          raws: raws,
          parsedByRaw: parsedByRaw,
          decisions: [...decisions, op],
          batches: batches,
          seen: nextSeen,
        );
    }
  }

  Map<String, Object?> toJson() => {
        'raws': raws.map((key, value) => MapEntry(key, value.toJson())),
        'parsedByRaw':
            parsedByRaw.map((key, value) => MapEntry(key, value.toJson())),
        'decisions': decisions.map((op) => op.toJson()).toList(),
        'batches': batches.map((op) => op.toJson()).toList(),
        'seen': seen.toList(),
      };
}
