#if GAME_CHECK_TESTS
import AppKit

@main @MainActor struct GameCheckTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--check" {
                do {
                    let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: CommandLine.arguments[2]))
                    let bytes = try input.read(upToCount: 512 * 1024 + 1) ?? Data()
                    try input.close()
                    guard let html = String(data: bytes, encoding: .utf8) else {
                        print("A UTF-8 HTML document is required.")
                        exit(2)
                    }
                    let result = await GameCheck.run(html: html)
                    let output = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                    print(String(decoding: output, as: UTF8.self))
                    exit(Int32(result["exitCode"] as? Int ?? 1))
                } catch { print(error); exit(2) }
            }
            guard CommandLine.arguments.count == 1 else {
                print("Usage: game-check [--check index.html]")
                exit(2)
            }
            var failures = 0
            func expect(_ name: String, _ html: String, _ passed: Bool, _ text: String = "") async {
                let row = await GameCheck.run(html: html)
                let output = row["output"] as? String ?? ""
                print(name, output)
                if row["passed"] as? Bool != passed || row["exitCode"] as? Int != (passed ? 0 : 1) ||
                    (!text.isEmpty && !output.contains(text)) {
                    failures += 1
                    print("UNEXPECTED", name)
                }
            }
            let surface = "<canvas id=game width=160 height=100></canvas>"
            let draw = "const c=document.querySelector('canvas').getContext('2d');c.fillRect(0,0,40,50);"
            await expect("motion", surface + "<script>\(draw) let i=0; function loop(){c.fillRect(++i,5,5,80);requestAnimationFrame(loop)} loop()</script>", true)
            await expect("control", surface + "<script>\(draw) document.onkeydown = () => c.fillRect(0,0,100,40)</script>", true)
            await expect("DOM", "<button onclick='this.textContent=\"Running\"'>Start</button>", true)
            await expect("empty", "", false)
            await expect("static", surface + "<script>\(draw)</script>", false, "No visible change")
            await expect("crash", surface + "<script>\(draw) throw Error('caught failure')</script>", false, "caught failure")
            await expect("missing", "<p>Placeholder</p>", false, "No visible canvas")
            await expect("policy", "<button onclick='this.textContent=\"Running\"'>Start</button><script>fetch('https://offline.invalid/test').catch(()=>{})</script>", false, "Blocked by offline policy")
            await expect("script", "<script src='https://offline.invalid/game.js'></script>", false, "Blocked by offline policy")
            await expect("navigation", "<script>location.href='https://offline.invalid/'</script>", false, "Blocked navigation")
            await expect("isolation", "<button onclick='this.textContent=\"Running\"'>Start</button><script>if(window.webkit?.messageHandlers?.reflect || navigator.geolocation || window.RTCPeerConnection) throw Error('Isolation failure')</script>", true)
            exit(failures == 0 ? 0 : 1)
        }
        app.run()
    }
}
#endif
