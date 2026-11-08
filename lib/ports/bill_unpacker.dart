final class UnpackedBill {
  const UnpackedBill({required this.fileName, required this.bytes});

  final String fileName;
  final List<int> bytes;
}

enum UnpackFailureKind { passwordRequired, wrongPassword, corrupt }

final class UnpackFailure implements Exception {
  const UnpackFailure(this.kind, this.message);

  final UnpackFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

/// 把邮件附件还原成 CSV。非压缩包原样返回。
abstract interface class BillUnpacker {
  Future<List<UnpackedBill>> unpack(
    List<int> bytes, {
    String? fileName,
    String? password,
  });
}
