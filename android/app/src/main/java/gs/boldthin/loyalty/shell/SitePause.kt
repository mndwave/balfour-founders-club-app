package gs.boldthin.loyalty.shell

// SITE-PAUSE-IN-APP-2026-12-18 (healer:458662b7): a paused site answers every page with the shared "Back soon" page
// (cms-editor-kit src/site-pause.ts), served as 503 with x-bt-site-paused: 1. Capacitor's BridgeWebViewClient loads
// errorPath on ANY main-frame HTTP error, so members saw the saved card and "No connection" instead of that page.
// Only a response carrying the marker is let through; every other HTTP error and every network failure still shows
// the saved card. Same file in randalls-rewards-app and balfour-founders-club-app: change both.
object SitePause {
    private const val HEADER = "x-bt-site-paused"

    @JvmStatic
    fun isPausePage(status: Int, headers: Map<String, String>?): Boolean =
        status == 503 && headers.orEmpty().any { (k, v) -> k.equals(HEADER, ignoreCase = true) && v.trim() == "1" }
}
