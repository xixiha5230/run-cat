import AppKit
import WebKit

/// 用系统 WebKit 渲染 Cat Pet 原版 React/CSS。
/// 不打包 Chromium；视觉和动画直接复用原版样式，App 只保留一个 WebContent 进程。
@MainActor
final class PetWebRenderer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let webView: WKWebView

    var onClick: () -> Bool = { false }
    var onMove: (CGFloat, CGFloat) -> Void = { _, _ in }
    var onDragEnd: () -> Void = {}
    var onContextMenu: () -> Void = {}
    var onIgnoreMouse: (Bool) -> Void = { _ in }

    private var loaded = false
    private var pendingScripts: [String] = []
    private var currentView: PetViewState
    private var currentSleepAfter: Double
    private var currentScale: Double
    private let initialJSON: String
    private let appCSS: String
    private let appJS: String

    init(view: PetViewState, sleepAfterSeconds: Double, scale: Double) {
        currentView = view
        currentSleepAfter = sleepAfterSeconds
        currentScale = scale

        let images = PetAssets.dataURLs()
        let initialObject: [String: Any] = [
            "view": Self.viewObject(view),
            "images": [
                "normal": images.normal,
                "done": images.done,
                "sleep": images.sleep
            ],
            "settings": [
                "sleepAfterSeconds": sleepAfterSeconds,
                "scale": 1.0
            ]
        ]
        initialJSON = Self.jsonString(initialObject)
        appCSS = Self.resourceText("app.css")
        appJS = Self.resourceText("app.js")

        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        configuration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        controller.add(self, name: "pet")
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        loadPage()
    }

    func update(view: PetViewState) {
        currentView = view
        evaluate("window.__runcatSetView(\(Self.jsonString(Self.viewObject(view))))")
    }

    func update(sleepAfterSeconds: Double) {
        currentSleepAfter = sleepAfterSeconds
        sendSettings()
    }

    func update(scale: Double) {
        currentScale = PetPreferences.clampScale(scale)
        sendSettings()
        applyCSScale()
    }

    private func sendSettings() {
        let settings: [String: Any] = [
            "sleepAfterSeconds": currentSleepAfter,
            "scale": 1.0
        ]
        evaluate("window.__runcatSetSettings(\(Self.jsonString(settings)))")
    }

    func sleepNow() {
        // React 的 onSleepNow 订阅在 didFinish 之后才挂上，延后一点再触发。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.evaluate(
                "window.__runcatSleepNow();" +
                "document.body.classList.add('sleep');" +
                "document.body.classList.add('has-sleep');"
            )
        }
    }

    func snapshot(to path: String) {
        webView.takeSnapshot(with: nil) { image, error in
            guard let image,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                NSLog("RunCat pet web snapshot failed: \(String(describing: error))")
                return
            }
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        let scripts = pendingScripts
        pendingScripts.removeAll()
        scripts.forEach { webView.evaluateJavaScript($0, completionHandler: nil) }
        // React 的 effect 订阅会在 didFinish 之后一点点才挂上，补推一次当前状态。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.loaded else { return }
            self.update(view: self.currentView)
            self.sendSettings()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSLog("RunCat pet web load failed: \(error)")
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        NSLog("RunCat pet web provisional load failed: \(error)")
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }
        switch type {
        case "click":
            let had = onClick()
            let id = body["id"] as? String ?? ""
            evaluate("window.__runcatResolveClick(\(Self.jsonString(id)), \(had ? "true" : "false"))")
        case "move":
            let x = (body["dx"] as? NSNumber)?.doubleValue ?? 0
            let y = (body["dy"] as? NSNumber)?.doubleValue ?? 0
            onMove(CGFloat(x), CGFloat(y))
        case "dragEnd":
            onDragEnd()
        case "menu":
            onContextMenu()
        case "ignore":
            if let value = body["value"] as? Bool {
                onIgnoreMouse(value)
            }
        default:
            break
        }
    }

    // MARK: - Page

    private func loadPage() {
        guard !appCSS.isEmpty, !appJS.isEmpty else {
            NSLog("RunCat pet web assets missing")
            return
        }
        let shim = """
        window.__runcat = {
          view: [], image: [], settings: [], sleep: [], cutout: [],
          initial: \(initialJSON),
          clickSeq: 0,
          clicks: {}
        };
        window.pet = {
          getInitialState: function() { return Promise.resolve(window.__runcat.initial); },
          onView: function(cb) { window.__runcat.view.push(cb); return function() {}; },
          onImage: function(cb) { window.__runcat.image.push(cb); return function() {}; },
          reloadImages: function() {},
          onSettings: function(cb) { window.__runcat.settings.push(cb); return function() {}; },
          onSleepNow: function(cb) { window.__runcat.sleep.push(cb); return function() {}; },
          onCutoutBusy: function(cb) { window.__runcat.cutout.push(cb); return function() {}; },
          setIgnoreMouse: function(v) { window.webkit.messageHandlers.pet.postMessage({type:'ignore', value:v}); },
          moveWindow: function(x,y) {
            if (!window.__runcat.dragStart) window.__runcat.dragStart = {x:x, y:y};
            var s = window.__runcat.dragStart;
            window.webkit.messageHandlers.pet.postMessage({type:'move', dx:x-s.x, dy:y-s.y});
          },
          dragEnd: function() { window.__runcat.dragStart = null; window.webkit.messageHandlers.pet.postMessage({type:'dragEnd'}); },
          click: function() {
            return new Promise(function(resolve) {
              window.__runcat.clickSeq += 1;
              var id = String(window.__runcat.clickSeq);
              window.__runcat.clicks[id] = resolve;
              window.webkit.messageHandlers.pet.postMessage({type:'click', id:id});
            });
          },
          contextMenu: function() { window.webkit.messageHandlers.pet.postMessage({type:'menu'}); },
          dropFile: function() {}
        };
        window.__runcatSetView = function(v) { window.__runcat.view.forEach(function(cb) { cb(v); }); };
        window.__runcatSetImage = function(v) { window.__runcat.image.forEach(function(cb) { cb(v); }); };
        window.__runcatSetSettings = function(v) { window.__runcat.settings.forEach(function(cb) { cb(v); }); };
        window.__runcatSleepNow = function() { window.__runcat.sleep.forEach(function(cb) { cb(); }); };
        window.__runcatResolveClick = function(id, had) {
          var resolve = window.__runcat.clicks[id];
          if (resolve) { delete window.__runcat.clicks[id]; resolve(had); }
        };
        """
        let html = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8"><style>\(appCSS)</style>
        <style id="runcat-scale">#stage{transform:scale(\(currentScale)) !important;transform-origin:50% 100% !important;}#bubble{transition:none !important;}</style>
        </head>
        <body class="idle"><div id="root"></div><script>\(shim)\n\(appJS)</script></body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func applyCSScale() {
        let value = String(format: "%.4f", currentScale)
        evaluate(
            "var s=document.getElementById('runcat-scale');" +
            "if(s){s.textContent='#stage{transform:scale(\(value)) !important;transform-origin:50% 100% !important;}#bubble{transition:none !important;}';}"
        )
    }

    private func evaluate(_ script: String) {
        guard loaded else {
            pendingScripts.append(script)
            return
        }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func viewObject(_ view: PetViewState) -> [String: Any] {
        [
            "state": view.state.rawValue,
            "text": view.text,
            "sub": view.sub
        ]
    }

    private static func jsonString(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else {
            return "null"
        }
        return string
    }

    private static func resourceText(_ name: String) -> String {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(
                resources
                    .appendingPathComponent("PetWeb", isDirectory: true)
                    .appendingPathComponent(name)
            )
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("PetWeb", isDirectory: true)
                .appendingPathComponent(name)
        )
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
        }
        return ""
    }
}
