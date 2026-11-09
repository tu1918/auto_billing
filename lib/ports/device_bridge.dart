/// 与采集无关的系统能力：导出文件。后续任务在这里扩展保活健康检查。
abstract interface class DeviceBridge {
  /// 把导出的诊断文件交给系统保存面板。返回 false 表示用户取消。
  Future<bool> saveFile(String path);
}
