import AppKit
import WebKit

/// One isolated, short-lived browser smoke test. No project file URL or app
/// message handler is exposed to the generated document.
@MainActor final class GameCheck: NSObject, WKNavigationDelegate, WKUIDelegate {
    static func run(html: String, completion: @escaping ([String: Any]) -> Void) {
        let check = GameCheck()
        check.begin(html, completion)
    }

    static func run(html: String) async -> [String: Any] {
        await withCheckedContinuation { continuation in
            run(html: html) { result in continuation.resume(returning: result) }
        }
    }

    private static let url = URL(string: "https://game-check.invalid/index.html")!
    private var completion: (([String: Any]) -> Void)?
    private var retained: GameCheck?
    private var page: WKWebView?
    private var initial = true
    private var responseAllowed = true
    private var started = false
    private var task: Task<Void, Never>?

    private func begin(_ html: String, _ done: @escaping ([String: Any]) -> Void) {
        completion = done
        guard !html.isEmpty, html.utf8.count <= 512 * 1024 else {
            finish(error: "Expected a nonempty HTML document up to 512 KiB.")
            return
        }
        retained = self
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isElementFullscreenEnabled = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        let scripts = WKUserContentController()
        scripts.addUserScript(WKUserScript(source: Self.restrict, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: Self.probe, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController = scripts
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 720), configuration: config)
        page = view
        view.uiDelegate = self
        view.navigationDelegate = self
        let headers = [
            "Content-Type": "text/html; charset=utf-8",
            // The synthetic origin has an empty, nonpersistent store. Allow
            // that origin so WebKit can report inline exceptions with details.
            "Content-Security-Policy": "sandbox allow-scripts allow-same-origin; default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:; base-uri 'none'; form-action 'none'; connect-src 'none'; frame-src 'none'; worker-src 'none'",
            "Permissions-Policy": "camera=(), microphone=(), geolocation=(), display-capture=(), payment=(), usb=()",
            "X-DNS-Prefetch-Control": "off",
            "Referrer-Policy": "no-referrer"
        ]
        let response = HTTPURLResponse(url: Self.url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        // WKWebView cold start can exceed ten seconds while a local model
        // occupies memory. The normal observation window is still 1.2 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            self?.finish(error: "Timed out checking the page.")
        }
        _ = view.loadSimulatedRequest(URLRequest(url: Self.url), response: response, responseData: Data(html.utf8))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = initial && !started && action.targetFrame?.isMainFrame == true &&
            action.request.url == Self.url && !action.shouldPerformDownload
        initial = false
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed { finish(error: "Blocked navigation during offline testing.") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let allowed = responseAllowed && !started && response.isForMainFrame && response.response.url == Self.url
        responseAllowed = false
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed { finish(error: "Blocked a second document during testing.") }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) { completionHandler(nil) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(error: error.localizedDescription)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(error: error.localizedDescription)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(error: "WebKit content process stopped.") }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !started, completion != nil else { return }
        started = true
        initial = false
        task = Task { @MainActor [weak self, weak webView] in
            do {
                var final = [String: Any]()
                // An unattached WebKit view suspends requestAnimationFrame.
                // Advance pending callbacks, sampling pixels every fifth tick.
                for tick in 0...30 {
                    if tick > 0 { try await Task.sleep(for: .milliseconds(40)) }
                    guard let webView, !Task.isCancelled else { return }
                    let result = try await webView.callAsyncJavaScript("return window.forgeProbe(tick)",
                        arguments: ["tick": tick], in: nil, contentWorld: .defaultClient)
                    if tick % 5 != 0 { continue }
                    guard let data = result as? [String: Any] else {
                        self?.finish(error: "Could not sample the game.")
                        return
                    }
                    final = data
                    if !(data["errors"] as? [String] ?? []).isEmpty { break }
                }
                self?.finish(final)
            } catch { self?.finish(error: error.localizedDescription) }
        }
    }

    private func finish(_ metrics: [String: Any] = [:], error: String? = nil) {
        guard let done = completion else { return }
        completion = nil
        task?.cancel()
        task = nil
        page?.navigationDelegate = nil
        page?.uiDelegate = nil
        page?.stopLoading()
        page = nil
        retained = nil
        var errors = metrics["errors"] as? [String] ?? []
        if let error { errors.append(error) }
        let canvases = metrics["canvases"] as? Int ?? 0
        let controls = metrics["controls"] as? Int ?? 0
        let input = metrics["inputEvents"] as? Int ?? 0
        let frames = metrics["assistedFrames"] as? Int ?? 0
        let drawn = metrics["drawn"] as? Bool ?? false
        let changed = metrics["changed"] as? Bool ?? false
        if errors.isEmpty {
            if canvases == 0 && controls == 0 { errors.append("No visible canvas or game controls.") }
            else if canvases > 0 && !drawn { errors.append("No visible drawing detected on the canvas.") }
            else if !changed { errors.append("No visible change detected during sampling.") }
        }
        let ok = errors.isEmpty
        let output = [
            "Offline WebKit game smoke test " + (ok ? "passed." : "failed."),
            "\(canvases) visible canvas(es), drawing detected \(drawn), frame changed \(changed), \(controls) controls.",
            "Advanced \(frames) offscreen animation frames and dispatched \(input) synthetic input events.",
            "Gameplay rules and input handling need separate checks."
        ] + errors
        done(["exitCode": ok ? 0 : 1, "output": output.joined(separator: "\n"), "truncated": false,
              "passed": ok, "errors": errors, "canvases": canvases, "controls": controls,
              "drawn": drawn, "changed": changed, "inputEvents": input, "assistedFrames": frames])
    }

    // WebRTC can use transports outside CSP connect-src. The test has no use
    // for it or for location APIs. Keep these unavailable from document start.
    private static let restrict = #"""
    (() => {
      for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'WebTransport']) {
        Object.defineProperty(window, name, {value: undefined, configurable: false});
      }
      Object.defineProperty(Navigator.prototype, 'geolocation', {value: undefined, configurable: false});
      // Keep the native request/cancel semantics. Only advance still-pending
      // callbacks on a hidden page, with the actual browser performance clock.
      const request = requestAnimationFrame.bind(window), cancel = cancelAnimationFrame.bind(window);
      const pending = new Map();
      window.requestAnimationFrame = fn => {
        const id = request(now => { if (pending.delete(id)) fn(now) });
        pending.set(id, fn);
        return id;
      };
      window.cancelAnimationFrame = id => { pending.delete(id); cancel(id) };
      addEventListener('forge-frame', () => {
        if (!document.hidden || !pending.size) return;
        const now = performance.now();
        dispatchEvent(new Event('forge-advanced'));
        for (const [id, fn] of Array.from(pending)) {
          if (!pending.delete(id)) continue;
          cancel(id);
          fn(now);
        }
      });
    })()
    """#

    // Measure in the isolated client world. Sample a scaled 2D copy rather
    // than modifying the source canvas or requesting its rendering context.
    private static let probe = #"""
    (() => {
      const errors = [];
      let assistedFrames = 0;
      addEventListener('forge-advanced', () => assistedFrames++);
      const record = message => { if(errors.length < 5) errors.push(String(message).slice(0, 240)) };
      addEventListener('error', event => record(event.message ? event.message + (event.lineno ? ' (line ' + event.lineno + ')' : '') : 'Resource could not load'), true);
      addEventListener('unhandledrejection', () => record('Unhandled promise rejection'));
      addEventListener('securitypolicyviolation', event => record('Blocked by offline policy (' + event.violatedDirective + ')'));
      const visible = element => {
        const r = element.getBoundingClientRect();
        const s = getComputedStyle(element);
        return r.width > 0 && r.height > 0 && s.visibility === 'visible' && s.opacity !== '0' &&
               r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth;
      };
      const snapshot = document.createElement('canvas');
      snapshot.width = 160; snapshot.height = 90;
      const ctx = snapshot.getContext('2d');
      let frame, dom, drawn = false, changed = false, inputEvents = 0, controls = 0, canvases = 0;
      function send(element, event) { element.dispatchEvent(event); inputEvents++ }
      function key(target, name, code, pressed) {
        send(target, new KeyboardEvent(pressed ? 'keydown' : 'keyup', {key:name, code, bubbles:true, cancelable:true}));
      }
      window.forgeProbe = tick => {
        dispatchEvent(new Event('forge-frame'));
        if (tick % 5) return null;
        const stage = tick / 5;
        const surfaces = Array.from(document.querySelectorAll('canvas')).filter(visible);
        const buttons = Array.from(document.querySelectorAll('button, [role=button], input[type=button]')).filter(visible);
        const canvas = surfaces[0];
        const target = canvas || document.body;
        controls = Math.max(controls, buttons.length);
        canvases = Math.max(canvases, surfaces.length);
        if (canvas && canvas.width && canvas.height) {
          ctx.clearRect(0, 0, 160, 90);
          ctx.drawImage(canvas, 0, 0, 160, 90);
          const pixels = new Uint32Array(ctx.getImageData(0, 0, 160, 90).data.buffer);
          drawn ||= pixels.some(p => p !== pixels[0]);
          if (frame && pixels.some((p,i) => p !== frame[i])) changed = true;
          frame = pixels;
        } else if (!canvases) {
          const state = document.body.innerText.slice(0, 2048) + Array.from(document.body.querySelectorAll('*'))
            .slice(0, 128).filter(visible).map(el => {
              const r = el.getBoundingClientRect();
              return [r.x,r.y,r.width,r.height].map(Math.round).join(',');
            }).join('|');
          if (dom !== undefined && dom !== state) changed = true;
          dom = state;
        }
        if (stage === 1 && !changed) {
          const start = buttons.find(b => /\b(play|start|serve|begin|launch)\b/i.test(b.innerText || b.value || ''));
          if (start) send(start, new MouseEvent('click', {bubbles:true, cancelable:true}));
          else { key(target, ' ', 'Space', true); key(target, ' ', 'Space', false) }
        }
        if (stage === 2 || stage === 3) key(target, 'ArrowUp', 'ArrowUp', stage === 2);
        if (stage === 4 || stage === 5) {
          key(target, 'ArrowDown', 'ArrowDown', stage === 4);
          const r = target.getBoundingClientRect();
          const point = {clientX:r.left+r.width/4, clientY:r.top+r.height*(stage===4?.25:.75), bubbles:true};
          send(target, new MouseEvent('mousemove', point));
          send(target, new PointerEvent('pointermove', point));
        }
        return {errors, canvases, controls, drawn, changed, inputEvents, assistedFrames};
      };
    })()
    """#
}
