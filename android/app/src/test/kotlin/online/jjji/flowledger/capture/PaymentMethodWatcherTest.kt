package online.jjji.flowledger.capture

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PaymentMethodWatcherTest {
    @Test
    fun `payment method click is relevant`() {
        assertTrue(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf(
                    "工商银行",
                    "储蓄卡(5590)",
                    "优先使用此方式，按支付顺序完成付款",
                ),
            ),
        )
    }

    @Test
    fun `password page is ignored`() {
        assertFalse(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf("请输入支付密码"),
            ),
        )
    }

    @Test
    fun `unrelated click is ignored`() {
        assertFalse(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf("返回", "完成"),
            ),
        )
    }

    @Test
    fun `cashier page with default method is read`() {
        assertTrue(
            PaymentMethodPageGate.accepts(
                listOf(
                    "收银台",
                    "订单金额 ¥89.90",
                    "付款方式",
                    "招商银行信用卡(8388)",
                    "立即支付",
                ),
            ),
        )
    }

    @Test
    fun `wallet settings without checkout action is ignored`() {
        assertFalse(
            PaymentMethodPageGate.accepts(
                listOf("付款方式", "零钱", "银行卡"),
            ),
        )
    }

    @Test
    fun `taobao flash sale sheet is read`() {
        assertTrue(
            PaymentMethodPageGate.accepts(
                listOf(
                    "淘宝闪购商户",
                    "¥22.80",
                    "有国家贴息利息9.3折可选",
                    "工商银行储蓄卡(5590)",
                    "优先使用此方式，按支付顺序完成付款",
                    "更改付款方式",
                    "极速付款",
                ),
            ),
        )
    }

    @Test
    fun `product page with huabei promo is ignored`() {
        assertFalse(
            PaymentMethodPageGate.accepts(
                listOf("¥28.8", "花呗分期立减 3 元", "立即购买"),
            ),
        )
    }
}
