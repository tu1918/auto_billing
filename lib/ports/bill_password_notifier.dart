/// 解压码识别结果的通知端口。
///
/// 采集与导入只关心「识别到哪些码、导入了哪个包」，具体怎么发通知由实现决定：
/// Android 目前走系统通知，iOS 后续可以换成另一套本地通知实现。
abstract interface class BillPasswordNotifier {
  Future<bool> notify({required String title, required String body});
}
