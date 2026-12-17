import SwiftUI
import WebKit

@MainActor
final class YouTubeBrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    private static var _shared: YouTubeBrowserModel?
    static var shared: YouTubeBrowserModel {
        if let existing = _shared { return existing }
        let created = YouTubeBrowserModel()
        _shared = created
        return created
    }

    /// Avoids spawning WebKit processes until the user actually opens the YouTube tab.
    static func pauseMediaIfLoaded() {
        _shared?.pauseMedia()
    }

    static let youtubeHome = URL(string: "https://m.youtube.com")!
    static let musicHome = URL(string: "https://music.youtube.com")!

    @Published private(set) var currentVideoID: String?
    @Published private(set) var pageTitle: String = ""
    @Published private(set) var currentURL: URL?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0

    let webView: WKWebView
    private var observations: [NSKeyValueObservation] = []
    private var didLoadInitial = false
    private var lastAutoDownloadedID: String?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = .default()

        // Lightweight script: hides "Open in YouTube App" upsells and respects Data Saver mode
        let cssAndSaverScript = """
        (function() {
            var style = document.createElement('style');
            style.textContent = `
                ytm-mobile-topbar-renderer .mobile-topbar-header-endpoint[href*="intent"],
                .open-app-button, ytm-promoted-sparkles-web-renderer,
                ytm-companion-ad-renderer, .ytm-autonav-bar,
                ytm-mealbar-promo-renderer, tp-yt-paper-dialog {
                    display: none !important;
                }
            `;
            (document.head || document.documentElement).appendChild(style);
        })();
        """
        let script = WKUserScript(source: cssAndSaverScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        config.userContentController.addUserScript(script)

        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_8 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.6 Mobile/15E148 Safari/604.1"

        observations = [
            webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.urlChanged(wv.url) }
            },
            webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.pageTitle = YouTubeBrowserModel.cleanTitle(wv.title ?? "") }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.canGoForward = wv.canGoForward }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.isLoading = wv.isLoading }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.progress = wv.estimatedProgress }
            }
        ]
    }

    func loadInitialIfNeeded() {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        let useMusic = UserDefaults.standard.bool(forKey: "ytMusicDefault")
        load(useMusic ? YouTubeBrowserModel.musicHome : YouTubeBrowserModel.youtubeHome)
    }

    func load(_ url: URL) {
        didLoadInitial = true
        webView.load(URLRequest(url: url))
    }

    func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let id = YouTubeBrowserModel.extractVideoID(from: trimmed),
           let watchURL = URL(string: "https://m.youtube.com/watch?v=\(id)") {
            load(watchURL)
            return
        }
        if let url = URL(string: trimmed), let host = url.host, host.contains("youtu") {
            load(url)
            return
        }
        var comps = URLComponents(string: "https://m.youtube.com/results")!
        comps.queryItems = [URLQueryItem(name: "search_query", value: trimmed)]
        if let url = comps.url { load(url) }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }

    func pauseMedia() {
        webView.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(v){v.pause();});", completionHandler: nil)
    }

    private func urlChanged(_ url: URL?) {
        currentURL = url
        let newID = YouTubeBrowserModel.videoID(from: url)
        currentVideoID = newID

        let dataSaver = UserDefaults.standard.object(forKey: "ytDataSaver") as? Bool ?? true
        if dataSaver && newID != nil {
            // Pause video stream shortly after navigation so cellular data isn't wasted before user taps play
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.pauseMedia()
            }
        }

        // Auto-Download mode: automatically downloads newly opened videos to the library/playlist
        if let id = newID,
           DownloadManager.shared.autoDownloadFromBrowser,
           id != lastAutoDownloadedID,
           !LibraryStore.shared.containsYouTube(id),
           !DownloadManager.shared.isDownloading(id) {
            lastAutoDownloadedID = id
            let title = pageTitle.isEmpty ? nil : pageTitle
            DownloadManager.shared.download(videoID: id, pageTitle: title)
        }
    }

    nonisolated static func cleanTitle(_ title: String) -> String {
        var t = title
        for suffix in [" - YouTube Music", " - YouTube"] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count))
        }
        return t
    }

    nonisolated static func videoID(from url: URL?) -> String? {
        guard let url = url,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = (comps.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }
        var candidate: String?
        if host.contains("youtu.be") {
            candidate = parts.first
        } else if host.contains("youtube.com") || host.contains("youtube-nocookie.com") {
            if url.path == "/watch" {
                candidate = comps.queryItems?.first(where: { $0.name == "v" })?.value
            } else if parts.count >= 2, ["shorts", "live", "embed", "v"].contains(parts[0]) {
                candidate = parts[1]
            }
        }
        guard let id = candidate, isValidVideoID(id) else { return nil }
        return id
    }

    /// Extracts a YouTube video ID from full URLs, schemeless URLs, share text, or raw 11-char IDs.
    nonisolated static func extractVideoID(from rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if isValidVideoID(trimmed) { return trimmed }

        if let direct = URL(string: trimmed), let id = videoID(from: direct) {
            return id
        }
        if !trimmed.contains("://"),
           let prefixed = URL(string: "https://" + trimmed),
           let id = videoID(from: prefixed) {
            return id
        }

        // Find any URL-like token inside shared text (e.g., "Song Name https://youtu.be/abc123def45")
        let pattern = "(?:https?://)?(?:(?:www|m|music)\\.)?(?:youtube\\.com/(?:watch\\?[^\\s]*v=|shorts/|live/|embed/)|youtu\\.be/)([A-Za-z0-9_-]{11})"
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let ns = trimmed as NSString
            if let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1 {
                let candidate = ns.substring(with: match.range(at: 1))
                if isValidVideoID(candidate) { return candidate }
            }
        }
        return nil
    }

    /// Detects a direct downloadable audio file URL (MP3, M4A, WAV, FLAC, AAC, etc.)
    nonisolated static func extractDirectAudioURL(from rawText: String) -> URL? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        let ext = url.pathExtension.lowercased()
        guard FileLocations.audioExtensions.contains(ext) else { return nil }
        return url
    }

    /// Extracts multiple YouTube video IDs and direct audio URLs from multi-line pasted text.
    nonisolated static func extractBatchInputs(from rawText: String) -> (videoIDs: [String], directURLs: [URL]) {
        var ids: [String] = []
        var direct: [URL] = []
        var seenIDs = Set<String>()
        var seenURLs = Set<String>()

        let tokens = rawText.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for token in tokens {
            if let id = extractVideoID(from: token), !seenIDs.contains(id) {
                seenIDs.insert(id)
                ids.append(id)
            } else if let url = extractDirectAudioURL(from: token), !seenURLs.contains(url.absoluteString) {
                seenURLs.insert(url.absoluteString)
                direct.append(url)
            }
        }
        return (ids, direct)
    }

    nonisolated private static func isValidVideoID(_ id: String) -> Bool {
        id.count == 11 && id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    // Open target=_blank links in the same web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let scheme = navigationAction.request.url?.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        attach(to: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if webView.superview !== uiView {
            attach(to: uiView)
        }
    }

    private func attach(to container: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}
