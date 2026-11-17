/// 本机数据的用户权利入口：导出账本、清除全部个人信息。
abstract interface class LocalData {
  /// 把 op_log 原样导出成一份 JSONL，返回文件路径。
  ///
  /// 导出内容包含采集原文，属于用户自己的数据；调用方必须提示它含敏感信息。
  Future<String> exportLedger();

  /// 删除应用私有目录下的账本、采集队列、诊断、账单、适配文件与偏好，
  /// 同时清空系统加密存储里的邮箱凭据。调用后应重启应用。
  Future<void> eraseAll();
}
