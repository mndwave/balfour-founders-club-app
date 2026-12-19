package gs.boldthin.loyalty.shell

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** SITE-PAUSE-IN-APP-2026-12-18 (healer:458662b7): only the kit's marked 503 is the pause page. */
class SitePauseTest {
    @Test fun theKitPausePageIsShown() {
        assertTrue(SitePause.isPausePage(503, mapOf("x-bt-site-paused" to "1")))
        assertTrue(SitePause.isPausePage(503, mapOf("X-BT-Site-Paused" to "1", "Retry-After" to "3600")))
    }

    @Test fun anyOtherHttpErrorKeepsTheSavedCard() {
        assertFalse(SitePause.isPausePage(503, null))
        assertFalse(SitePause.isPausePage(503, mapOf("Retry-After" to "3600")))
        assertFalse(SitePause.isPausePage(503, mapOf("x-bt-site-paused" to "0")))
        assertFalse(SitePause.isPausePage(500, mapOf("x-bt-site-paused" to "1")))
    }
}
