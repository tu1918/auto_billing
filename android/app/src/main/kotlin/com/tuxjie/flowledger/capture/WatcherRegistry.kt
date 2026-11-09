package com.tuxjie.flowledger.capture

/**
 * 采集来源注册表。来源彼此并列，没有优先级；
 * 页面来源在支持无障碍采集的任务里再登记进来。
 */
object WatcherRegistry {
    val notification: NotificationWatcher = NotificationWatcher
    val sms: SmsWatcher = SmsWatcher

    val all: List<BillingWatcher> = listOf(notification, sms)

    fun byId(id: String): BillingWatcher? = all.firstOrNull { it.id == id }
}
