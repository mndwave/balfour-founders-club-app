package gs.boldthin.balfour.foundersclub;

import android.graphics.Color;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;

import androidx.core.view.WindowCompat;

import com.getcapacitor.Bridge;
import com.getcapacitor.BridgeActivity;
import com.getcapacitor.BridgeWebViewClient;
import gs.boldthin.loyalty.card.CardBrand;
import gs.boldthin.loyalty.card.MemberCardOverlay;
import gs.boldthin.loyalty.shell.LoyaltyShell;
import gs.boldthin.loyalty.shell.SitePause;

public class MainActivity extends BridgeActivity {
    // BALFOUR-OFFLINE-LOAD-TIMEOUT-2026-10-19 (healer:52c5943e, port of Randalls RR-OFFLINE-LOAD-TIMEOUT):
    // errorPath only fires on a load ERROR. With a weak venue signal the live site can stall with no
    // error at all and the member sees a blank page. If the live page has not become visible within
    // this bound, show the saved card (www/offline.html).
    private static final long LIVE_LOAD_TIMEOUT_MS = 6000;
    private static final String LIVE_URL = "https://founders.balfourwinery.com";

    // LOYALTY-NATIVE-CARD-BALFOUR-2026-10-20 (healer:716e5320, sub-task of healer:cdefd3a3): whenever the live
    // site cannot paint (the error page is loading), the member card covers it at once from the device
    // snapshot: the bundled offline copy of the web My ID card (CardPage, CARD-PAGE-WEBVIEW-2026-10-24), so the
    // QR never waits on the network.
    // www/offline.html stays underneath for a member with no saved card yet. Closing the card goes back to
    // the live site.
    private MemberCardOverlay card;

    // LOYALTY-NATIVE-SHELL-2026-10-20 (healer:6d37d06c, port of healer:1c19eae5): the native shell. Screens this build
    // opens from the device (the card, as the screen gate allows; history is the live page, CARD-PAGE-WEBVIEW-2026-10-24,
    // healer:4b3d7c53); every other screen stays the hosted
    // page in this one bridge WebView, which keeps every Capacitor plugin the pages use. See
    // gs.boldthin.loyalty.shell.LoyaltyShell.
    private LoyaltyShell shell;

    // ANDROID-15-EDGE-TO-EDGE-NEVER-ENGAGED-2026-07-30 (Kyle, live device
    // investigation — read @capacitor/status-bar's ACTUAL Java source, not
    // just docs): setOverlaysWebView(true) calls the DEPRECATED
    // Window#setStatusBarColor()/View#setSystemUiVisibility() — both
    // confirmed no-ops for apps targeting API 35+. Every fix before this one
    // controlled what's PAINTED once edge-to-edge is active — none of them
    // could matter if edge-to-edge itself never actually engaged.
    //
    // ACTIONBAR-REAPPEARED-2026-07-30: androidx.activity.EdgeToEdge.enable()
    // was tried first and DID engage real edge-to-edge (confirmed — hero
    // image genuinely reached the true top) but had a confirmed side effect
    // on this AppCompatActivity-based BridgeActivity: it made the native
    // ActionBar reappear (a real android:id/action_bar containing a
    // "Founders Club" title TextView, confirmed via a local Android 15
    // emulator + `adb shell uiautomator dump` view-hierarchy inspection —
    // NOT visible from a screenshot alone, needed the actual view tree).
    // getSupportActionBar().hide() did NOT suppress it (tested). A/B tested
    // by commenting EdgeToEdge.enable() out entirely on the same emulator —
    // the fake title bar vanished completely, confirming it as the trigger.
    // WindowCompat.setDecorFitsSystemWindows(window, false) is the lower-
    // level call EdgeToEdge.enable() wraps internally, without whatever
    // extra window-feature negotiation triggers the ActionBar side effect.
    @Override
    public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            getWindow().setStatusBarContrastEnforced(false);
            getWindow().setNavigationBarContrastEnforced(false);
        }
        // WHITE-BAND-AFTER-EDGE-TO-EDGE-2026-07-30 (Kyle, live device test:
        // "really broken white bar at the top" — a real change from the
        // previous black band, confirming EdgeToEdge.enable() above
        // genuinely engaged edge-to-edge for the first time in this
        // investigation). android.webkit.WebView has its OWN default
        // background (white) as a distinct child view, separate from the
        // Activity's android:windowBackground (already set to cream) —
        // before the WebView's own content/CSS has composited a frame,
        // the WebView's raw default paints through instead. getBridge() is
        // only initialised inside super.onCreate() above, so this must run
        // after it, not before (unlike EdgeToEdge.enable()).
        if (getBridge() != null && getBridge().getWebView() != null) {
            getBridge().getWebView().setBackgroundColor(Color.parseColor("#fbf6ed"));
        }
    }

    @Override
    protected void load() {
        // The bridge loads its first page inside super.load(): the shell's JS interface and document-start script go
        // on the WebView before that, or the first page would never see them.
        card = new MemberCardOverlay(this, CardBrand.BALFOUR, BalfourCard.ART, () -> {
            reloadLiveIfOnErrorPage();
            if (shell != null) shell.onCardClosed();
        });
        WebView wv = findViewById(com.getcapacitor.android.R.id.webview);
        if (wv != null) {
            shell = BalfourShell.create(this, wv, card);
            shell.installBeforeFirstLoad();
        }
        super.load();
        Bridge b = getBridge();
        if (b != null) b.setWebViewClient(new TimeoutClient(b, () -> card.show(), shell));
    }

    @Override
    public void onResume() {
        super.onResume();
        if (shell != null) shell.onResume();
    }

    @Override
    public void onStart() {
        super.onStart();
        // Keep the saved card current while the member is online, so an offline launch shows today's card.
        MemberCardOverlay.prewarm(this, CardBrand.BALFOUR);
    }

    private void reloadLiveIfOnErrorPage() {
        Bridge b = getBridge();
        if (b == null) return;
        WebView wv = b.getWebView();
        String errorUrl = b.getErrorUrl();
        String current = wv.getUrl();
        if (errorUrl != null && current != null && current.startsWith(errorUrl)) wv.loadUrl(LIVE_URL);
    }

    private static class TimeoutClient extends BridgeWebViewClient {
        private final Bridge bridge;
        private final Runnable onErrorPage;
        private final LoyaltyShell shell;
        private final Handler handler = new Handler(Looper.getMainLooper());
        private Runnable pending;
        // A main-frame load error shows the card at once, not only via the error page starting: WebView can
        // commit its own "Webpage not available" page over Capacitor's errorPath load, and that commit
        // disarms the stall timer, so the card would never show.
        private boolean mainFrameFailed;

        TimeoutClient(Bridge bridge, Runnable onErrorPage, LoyaltyShell shell) {
            super(bridge);
            this.bridge = bridge;
            this.onErrorPage = onErrorPage;
            this.shell = shell;
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (shell != null && request.isForMainFrame() && shell.interceptNavigation(request.getUrl().toString())) return true;
            return super.shouldOverrideUrlLoading(view, request);
        }

        private boolean isLive(String url) {
            return url != null && url.startsWith(LIVE_URL);
        }

        private void disarm() {
            if (pending != null) handler.removeCallbacks(pending);
            pending = null;
        }

        @Override
        public void onPageStarted(WebView view, String url, Bitmap favicon) {
            super.onPageStarted(view, url, favicon);
            disarm();
            final String errorUrl = bridge.getErrorUrl();
            if (errorUrl != null && url != null && url.startsWith(errorUrl)) {
                onErrorPage.run();
                return;
            }
            if (!isLive(url)) return;
            mainFrameFailed = false;
            if (errorUrl == null) return;
            pending = () -> {
                pending = null;
                view.loadUrl(errorUrl);
            };
            handler.postDelayed(pending, LIVE_LOAD_TIMEOUT_MS);
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            super.onReceivedError(view, request, error);
            if (!request.isForMainFrame()) return;
            disarm();
            mainFrameFailed = true;
            onErrorPage.run();
        }

        // SITE-PAUSE-IN-APP-2026-12-18 (healer:458662b7): the "Back soon" page of a paused site is a 503. Leave it on
        // screen: skip Capacitor's errorPath load (its handler otherwise only tells WebViewListeners; no plugin here hears it).
        @Override
        public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse errorResponse) {
            if (request.isForMainFrame() && SitePause.isPausePage(errorResponse.getStatusCode(), errorResponse.getResponseHeaders())) return;
            super.onReceivedHttpError(view, request, errorResponse);
        }

        @Override
        public void onPageCommitVisible(WebView view, String url) {
            super.onPageCommitVisible(view, url);
            disarm();
        }

        @Override
        public void onPageFinished(WebView view, String url) {
            super.onPageFinished(view, url);
            if (shell != null) shell.onPageFinished(view, url);
            disarm();
            final String errorUrl = bridge.getErrorUrl();
            if (mainFrameFailed && isLive(url) && errorUrl != null) {
                mainFrameFailed = false;
                handler.post(() -> view.loadUrl(errorUrl));
            }
        }
    }
}
