/// 系统加密存储。只放凭据，不放账本数据。
abstract interface class SecureStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);

  /// 清除本应用写入的全部凭据，用于“清除本机数据”。
  Future<void> deleteAll();
}
