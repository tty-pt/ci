import AVFoundation
import os
import UIKit
import WebKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    private let logger = Logger(subsystem: "pt.tty.axil", category: "app")
    var window: UIWindow?
    private var webView: WKWebView?

    private var hasAudioCapability: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
    }

    private var hasCameraCapability: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    private func isLocalAppURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost"
    }

    private func startEmbeddedRuntime() -> Int32 {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)

        // axil_embed.c links <support>/htdocs -> assetDir and copies any bundled
        // <assetDir>/../seed/* files into <support>/var on first run without
        // overwriting existing user data.
        let assetDir = Bundle.main.resourceURL?.appendingPathComponent("htdocs").path ?? "htdocs"
        return app_start(support.path, assetDir, 0)
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let port = startEmbeddedRuntime()

        let vc = UIViewController()
        vc.view.backgroundColor = .systemBackground

        let config = WKWebViewConfiguration()
        if hasAudioCapability || hasCameraCapability {
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
        }

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.translatesAutoresizingMaskIntoConstraints = false
        vc.view.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor),
            wv.bottomAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.trailingAnchor),
        ])
        webView = wv

        if port > 0, let url = URL(string: "http://127.0.0.1:\(port)/") {
            logger.notice("AxilApp: server started on \(url.absoluteString, privacy: .public)")
            wv.load(URLRequest(url: url))
        } else {
            logger.error("AxilApp: embedded server failed to start")
            wv.loadHTMLString(
                "<html><body><h2>Embedded server failed to start</h2></body></html>",
                baseURL: nil
            )
        }

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = vc
        win.makeKeyAndVisible()
        window = win
        return true
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        if app_port() == 0 {
            let port = startEmbeddedRuntime()
            if port > 0, let url = URL(string: "http://127.0.0.1:\(port)/") {
                logger.notice("AxilApp: server restarted on \(url.absoluteString, privacy: .public)")
                webView?.load(URLRequest(url: url))
            }
        }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        app_stop()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if isLocalAppURL(url) {
            decisionHandler(.allow)
            return
        }
        if let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto", "tel"].contains(scheme),
           navigationAction.targetFrame?.isMainFrame != false {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let loaded = webView.url?.absoluteString ?? ""
        logger.notice("AxilApp: page loaded \(loaded, privacy: .public)")
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if isLocalAppURL(url) {
                webView.load(navigationAction.request)
            } else {
                UIApplication.shared.open(url)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let allowed: Bool
        switch type {
        case .microphone:
            allowed = hasAudioCapability
        case .camera:
            allowed = hasCameraCapability
        case .cameraAndMicrophone:
            allowed = hasAudioCapability && hasCameraCapability
        @unknown default:
            allowed = false
        }
        guard allowed else {
            decisionHandler(.deny)
            return
        }
        if hasAudioCapability {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker, .allowBluetooth]
            )
            try? session.setActive(true)
        }
        decisionHandler(.prompt)
    }
}
