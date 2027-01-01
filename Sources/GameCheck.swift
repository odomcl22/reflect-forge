import AppKit
import WebKit

/// One isolated, short-lived browser smoke test. No project file URL or app
/// message handler is exposed to the generated document.
@MainActor final class GameCheck: NSObject, WKNavigationDelegate, WKUIDelegate {
    typealias Capture = @MainActor (WKWebView,Int) async throws -> Void
    private var playSteps: [[String:Any]]?
    private var capture: Capture?

    static func run(html: String, paddle: Bool = false, steps: [[String:Any]] = [], capture: Capture? = nil) async -> [String: Any] {
        guard GamePlay.valid(steps) else {
            return ["exitCode":2,"passed":false,"error":"Invalid or oversized play plan.","output":"Invalid or oversized play plan."]
        }
        func session(_ play: [[String:Any]]?) async -> [String:Any] {
            await withCheckedContinuation { continuation in
                let check=GameCheck()
                check.paddle=paddle
                check.playSteps=play
                check.capture=play == nil ? nil : capture
                check.begin(html) { result in continuation.resume(returning:result) }
            }
        }
        var result=await session(nil)
        #if GAME_CHECK_TESTS
        if scenario != nil { return result }
        #endif
        var errors=result["errors"] as? [String] ?? []
        let noChange="No visible change detected during sampling."
        let noControls="No visible canvas or game controls."
        if errors.contains(where:{$0 != noChange && $0 != noControls}) {return result}
        // Start from a clean board. A scripted test never inherits smoke-test input.
        let play=await session(steps)
        guard let attempts=play["attempts"] as? Int, let changed=play["changed"] as? Int,
              let checks=play["checks"] as? Int, let failure=play["failure"] as? String else {
            return play
        }
        if changed>0 && attempts>0 { errors.removeAll{$0==noChange || $0==noControls} }
        if !failure.isEmpty { errors.insert(failure,at:0) }
        let passed=errors.isEmpty
        var lines=["Offline WebKit playtest "+(passed ? "passed." : "failed."),
                   "\(attempts) actions, \(changed) visible changes, \(checks) rule checks."]
        if checks==0 {lines.append("Exploratory coverage only. Motion alone cannot verify input or game rules.")}
        if paddle {lines.append("Tested both paddle directions and ball motion.")}
        result["play"]=play
        result["passed"]=passed
        result["exitCode"]=passed ? 0 : 1
        result["errors"]=errors
        result["output"]=(lines+errors).joined(separator:"\n")
        return result
    }

    #if GAME_CHECK_TESTS
    // Only the test executable can install a scenario. Never accept a probe from a page.
    static var scenario: (@MainActor (WKWebView) async throws -> [String: Any])?
    #endif
    private static let url = URL(string: "https://game-check.invalid/index.html")!
    private var completion: (([String: Any]) -> Void)?
    private var retained: GameCheck?
    private var page: WKWebView?
    private var initial = true
    private var responseAllowed = true
    private var started = false
    private var paddle = false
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
                #if GAME_CHECK_TESTS
                if let scenario = Self.scenario, let webView {
                    let result = try await scenario(webView)
                    self?.finish(scenarioResult: result)
                    return
                }
                #endif
                if let steps=self?.playSteps, let webView {
                    let result=try await GamePlay.play(webView,steps:steps,capture:self?.capture)
                    self?.finish(scenarioResult:result)
                    return
                }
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

    private func finish(_ metrics: [String: Any] = [:], error: String? = nil, scenarioResult: [String: Any]? = nil) {
        guard let done = completion else { return }
        completion = nil
        task?.cancel()
        task = nil
        page?.navigationDelegate = nil
        page?.uiDelegate = nil
        page?.stopLoading()
        page = nil
        retained = nil
        if let scenarioResult { done(scenarioResult); return }
        var errors = metrics["errors"] as? [String] ?? []
        if let error {
            if !error.hasPrefix("Blocked") && !error.hasPrefix("Expected a nonempty") {
                done(["exitCode":2,"passed":false,"error":error,"errors":[error],"output":error])
                return
            }
            errors.append(error)
        }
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
        if paddle && errors.isEmpty {
            if metrics["reversed"] as? Bool != true {
                errors.append("No paddle visibly moved up and back down after ArrowUp and ArrowDown. Read the pressed keys each frame and clamp the left paddle to the canvas.")
            }
            if metrics["centerMotion"] as? Bool != true {
                errors.append("No ball motion detected near the middle of the court. Start the ball with nonzero velocity.")
            }
        }
        let ok = errors.isEmpty
        let output = [
            "Offline WebKit game smoke test " + (ok ? "passed." : "failed."),
            "\(canvases) visible canvas(es), drawing detected \(drawn), frame changed \(changed), \(controls) controls.",
            "Advanced \(frames) offscreen animation frames and dispatched \(input) synthetic input events.",
            paddle ? "Sampled both paddle directions and center motion. Scoring and opponent behavior need separate checks." : "Gameplay rules and input handling need separate checks."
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
      // A side paddle should move up during the first held key and down
      // during the second. Compare the centroids of vacated and newly drawn
      // pixels against the same baseline, excluding the center and HUD.
      let baseline, focusTarget, centerMotion=false, reversed=false;
      const shifts = [];
      function measure(pixels,stage) {
        if (stage===0 || stage===2 || stage===4) baseline=pixels;
        if (stage!==1 && stage!==3 && stage!==5) return;
        let middle=0;
        const movement=[0,0], counts=[0,0];
        for(let i=0;i<pixels.length;i++){
          if(baseline[i]===pixels[i])continue;
          const x=i%160, y=Math.floor(i/160);
          if(x>=40 && x<120 && y>=15 && y<80)middle++;
          if(x>=32 && x<128)continue;
          const side=x<32?0:1;
          const background=baseline[y*160+(side?120:39)];
          const sign=Number(pixels[i]!==background)-Number(baseline[i]!==background);
          if(sign){movement[side]+=sign*y;counts[side]++}
        }
        centerMotion ||= middle>=2;
        if(stage===3 || stage===5) {
          const delta=counts.map((n,i)=>n>=2 ? movement[i]/n : 0);
          if(stage===3) shifts.push(...delta);
          if(stage===5) reversed=delta.some((d,i)=>d>1 && shifts[i]<-1);
        }
      }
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
        if (stage === 0 && !surfaces.length) {
          const unreadable = buttons.find(b => {
            if (b.children.length || !b.innerText?.trim() || b.disabled) return false;
            const s = getComputedStyle(b);
            return s.color === s.backgroundColor && s.color.startsWith('rgb(') &&
              s.backgroundImage === 'none' && s.textShadow === 'none' && s.webkitTextFillColor === s.color;
          });
          if (unreadable) record('Invisible button label. The text and solid background are the same color on button '+(buttons.indexOf(unreadable)+1)+'.');
        }
        const canvas = surfaces[0];
        const target = canvas || document.body;
        controls = Math.max(controls, buttons.length);
        canvases = Math.max(canvases, surfaces.length);
        if (canvas && canvas.width && canvas.height) {
          ctx.clearRect(0, 0, 160, 90);
          ctx.drawImage(canvas, 0, 0, 160, 90);
          const pixels = new Uint32Array(ctx.getImageData(0, 0, 160, 90).data.buffer);
          measure(pixels, stage);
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
          const control = start || (!canvas && buttons.find(b => !b.disabled &&
            !/\b(reset|restart|quit|exit)\b/i.test(b.innerText || b.value || '')));
          if (control) {
            if (!start && !canvas && buttons.length > 1 && control.tagName === 'BUTTON') {
              control.focus({preventScroll:true});
              if (document.activeElement === control)
                focusTarget = {control, count:buttons.length, index:buttons.indexOf(control)};
            }
            send(control, new MouseEvent('click', {bubbles:true, cancelable:true}));
          }
          else { key(target, ' ', 'Space', true); key(target, ' ', 'Space', false) }
        }
        // A re-render can change the board while silently losing keyboard focus.
        // Only flag an orphaned focus on a replaced, still playable button grid.
        if (stage === 2 && focusTarget && !focusTarget.control.isConnected &&
            document.activeElement === document.body && buttons.length === focusTarget.count &&
            buttons[focusTarget.index].tagName === 'BUTTON' && !buttons[focusTarget.index].disabled)
          record('Keyboard focus fell back to BODY after activating button '+(focusTarget.index+1)+
            '. Preserve the active button or restore focus to its replacement after rendering.');
        if (stage === 2 || stage === 3) key(target, 'ArrowUp', 'ArrowUp', stage === 2);
        if (stage === 4 || stage === 5) {
          key(target, 'ArrowDown', 'ArrowDown', stage === 4);
          const r = target.getBoundingClientRect();
          const point = {clientX:r.left+r.width/4, clientY:r.top+r.height*(stage===4?.25:.75), bubbles:true};
          send(target, new MouseEvent('mousemove', point));
          send(target, new PointerEvent('pointermove', point));
        }
        return {errors, canvases, controls, drawn, changed, inputEvents, assistedFrames, reversed, centerMotion};
      };
    })()
    """#
}
