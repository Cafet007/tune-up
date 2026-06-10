import AVFoundation
import Foundation
import SwiftUI
import WebKit

/// Plays YouTube videos by hosting YouTube's own iframe player inside a hidden WKWebView.
/// YouTube's JS handles cipher + n-transform + throttling, so we never touch googlevideo
/// URLs directly — playback works continuously without our own cipher pipeline.
@MainActor
final class YouTubeIframePlayer: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    enum State: Int {
        case unstarted = -1
        case ended = 0
        case playing = 1
        case paused = 2
        case buffering = 3
        case cued = 5
    }

    @Published private(set) var state: State = .unstarted
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isReady: Bool = false
    @Published private(set) var lastError: String?

    /// Called every time playback state changes (driven by YT.PlayerState events).
    var onStateChange: ((State) -> Void)?

    private var webView: WKWebView?
    private var pendingVideoId: String?
    private var pendingPlayOnReady = true

    override init() {
        super.init()
    }

    /// Attach to a WKWebView from SwiftUI (UIViewRepresentable). Called once at setup.
    func install(webView: WKWebView) {
        guard self.webView == nil else { return }
        let userContent = webView.configuration.userContentController
        userContent.add(self, name: "ytplayer")
        webView.navigationDelegate = self
        self.webView = webView
        loadHtml()
    }

    func loadVideo(videoId: String, autoplay: Bool = true) {
        pendingVideoId = videoId
        pendingPlayOnReady = autoplay
        guard isReady, let webView else { return }
        let js = "loadVideo('\(videoId)', \(autoplay ? "true" : "false"));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func play() {
        webView?.evaluateJavaScript("if (window.player) player.playVideo();")
    }

    func pause() {
        webView?.evaluateJavaScript("if (window.player) player.pauseVideo();")
    }

    func seek(to seconds: Double) {
        webView?.evaluateJavaScript("if (window.player) player.seekTo(\(max(0, seconds)), true);")
    }

    func stop() {
        webView?.evaluateJavaScript("if (window.player) player.stopVideo();")
    }

    var isPlaying: Bool { state == .playing }

    // MARK: - WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Loading the YouTube iframe HTML triggers onYouTubeIframeAPIReady internally;
        // we wait for the `ready` message instead of acting here.
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.lastError = "WebView load failed: \(error.localizedDescription)" }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.lastError = "WebView provisional failed: \(error.localizedDescription)" }
    }

    // MARK: - WKScriptMessageHandler

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any],
              let type = payload["type"] as? String else { return }
        Task { @MainActor in self.handle(type: type, payload: payload) }
    }

    private func handle(type: String, payload: [String: Any]) {
        switch type {
        case "ready":
            isReady = true
            NSLog("[MetrolistIframe] player ready")
            if let videoId = pendingVideoId {
                loadVideo(videoId: videoId, autoplay: pendingPlayOnReady)
            }
        case "state":
            if let raw = payload["state"] as? Int, let s = State(rawValue: raw) {
                state = s
                onStateChange?(s)
            }
            if let t = payload["time"] as? Double { currentTime = t }
            if let d = payload["duration"] as? Double, d > 0 { duration = d }
        case "tick":
            if let t = payload["time"] as? Double { currentTime = t }
            if let d = payload["duration"] as? Double, d > 0 { duration = d }
        case "error":
            let code = payload["code"] as? Int ?? -1
            lastError = "YouTube player error (code \(code))"
            NSLog("[MetrolistIframe] error code=\(code)")
        default:
            break
        }
    }

    // MARK: - HTML

    private func loadHtml() {
        // Use youtube-nocookie.com — same player, fewer cookie-based restrictions.
        webView?.loadHTMLString(Self.iframeHtml, baseURL: URL(string: "https://www.youtube-nocookie.com"))
    }

    private static let iframeHtml = """
    <!DOCTYPE html>
    <html><head>
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
    <style>
      html, body { margin: 0; padding: 0; background: black; height: 100%; width: 100%; overflow: hidden; }
      #player { width: 100%; height: 100%; }
    </style>
    </head><body>
    <div id="player"></div>
    <script src="https://www.youtube.com/iframe_api"></script>
    <script>
      var player;
      var tickHandle;
      function post(obj) {
        try { window.webkit.messageHandlers.ytplayer.postMessage(obj); } catch (e) {}
      }
      function onYouTubeIframeAPIReady() {
        player = new YT.Player('player', {
          host: 'https://www.youtube-nocookie.com',
          height: '100%', width: '100%',
          playerVars: { autoplay: 1, controls: 1, modestbranding: 1, playsinline: 1, rel: 0, fs: 0, disablekb: 1, iv_load_policy: 3, enablejsapi: 1, origin: 'https://www.youtube-nocookie.com' },
          events: {
            'onReady': function() { post({ type: 'ready' }); startTicks(); registerMediaSession(); },
            'onStateChange': function(e) {
              post({
                type: 'state',
                state: e.data,
                time: player.getCurrentTime ? player.getCurrentTime() : 0,
                duration: player.getDuration ? player.getDuration() : 0
              });
              updateMediaSessionState(e.data);
            },
            'onError': function(e) { post({ type: 'error', code: e.data }); }
          }
        });
      }
      function registerMediaSession() {
        if (!('mediaSession' in navigator)) return;
        navigator.mediaSession.metadata = new MediaMetadata({
          title: 'Metrolist',
          artist: 'YouTube',
        });
        try { navigator.mediaSession.setActionHandler('play', function() { if (player) player.playVideo(); }); } catch (e) {}
        try { navigator.mediaSession.setActionHandler('pause', function() { if (player) player.pauseVideo(); }); } catch (e) {}
        try { navigator.mediaSession.setActionHandler('seekto', function(d) { if (player && d.seekTime != null) player.seekTo(d.seekTime, true); }); } catch (e) {}
      }
      function updateMediaSessionState(ytState) {
        if (!('mediaSession' in navigator)) return;
        // YT 1 = playing, 2 = paused, 3 = buffering
        if (ytState === 1) navigator.mediaSession.playbackState = 'playing';
        else if (ytState === 2) navigator.mediaSession.playbackState = 'paused';
      }
      function loadVideo(id, autoplay) {
        if (!player) return;
        if (autoplay) {
          player.loadVideoById(id);
        } else {
          player.cueVideoById(id);
        }
      }
      function startTicks() {
        if (tickHandle) clearInterval(tickHandle);
        tickHandle = setInterval(function() {
          if (!player || !player.getCurrentTime) return;
          post({
            type: 'tick',
            time: player.getCurrentTime(),
            duration: player.getDuration()
          });
        }, 500);
      }
    </script>
    </body></html>
    """
}

/// SwiftUI bridge that mounts a single WKWebView and hands it to the player on first appear.
/// Stays in the view hierarchy (1×1 hidden) so iframe audio can play.
struct YouTubeIframePlayerView: UIViewRepresentable {
    let player: YouTubeIframePlayer

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Both of these make iOS treat the WebView as a "real" media player,
        // which is required for the audio session to honor background playback.
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.userContentController = WKUserContentController()
        let prefs = WKWebpagePreferences()
        prefs.preferredContentMode = .mobile
        config.defaultWebpagePreferences = prefs
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.allowsBackForwardNavigationGestures = false
        player.install(webView: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
