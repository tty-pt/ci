import UIKit
import WebKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var webView: WKWebView?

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
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        vc.view = wv
        webView = wv

        if port > 0, let url = URL(string: "http://127.0.0.1:\(port)/") {
            wv.load(URLRequest(url: url))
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
                webView?.load(URLRequest(url: url))
            }
        }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        app_stop()
    }
}
