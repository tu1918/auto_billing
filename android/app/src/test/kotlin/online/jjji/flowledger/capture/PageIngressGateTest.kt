package online.jjji.flowledger.capture

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PageIngressGateTest {
    @Test
    fun ordinaryTextWithoutPaymentSuccessWordPassesTechnicalGate() {
        val reason = PageIngressGate.rejectReason(
            editable = false,
            truncated = false,
            lines = listOf("今天天气", "22 度"),
            privacyWords = listOf("密码", "验证码"),
        )

        assertNull(reason)
    }

    @Test
    fun passwordPageIsRejected() {
        val reason = PageIngressGate.rejectReason(
            editable = false,
            truncated = false,
            lines = listOf("请输入支付密码", "123456"),
            privacyWords = listOf("密码", "验证码"),
        )

        assertEquals(PageIngressGate.REASON_PRIVACY, reason)
    }
}
