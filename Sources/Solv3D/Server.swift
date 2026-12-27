#if os(macOS) && !PORTABLE
import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

/// Lightweight zero-dependency Live Interactive Viewer + Hot-Reload HTTP Server (`solv3d serve model.s3d`)
/// Streams Metal GPU renders on orbit drag & file edits at interactive speed directly to the browser.
public final class LiveServer {
    private let filePath: String
    private let port: UInt16
    private let metal: MetalEngine

    public init(filePath: String, port: UInt16, metal: MetalEngine) {
        self.filePath = filePath
        self.port = port
        self.metal = metal
    }

    public func run() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DSLError("failed to create server socket") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            close(fd)
            throw DSLError("failed to bind port \(port)")
        }
        listen(fd, 16)
        print("solv3d live studio running at http://127.0.0.1:\(port)  (GPU: \(metal.gpuName))")
        print("watching: \(filePath)")

        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &clientLen)
                }
            }
            if client < 0 { continue }
            handleClient(client)
            close(client)
        }
    }

    private func handleClient(_ fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = read(fd, &buf, buf.count)
        guard n > 0, let req = String(bytes: buf[0..<n], encoding: .utf8) else { return }
        let firstLine = req.split(separator: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let target = parts.count >= 2 ? String(parts[1]) : "/"

        if target.hasPrefix("/frame") {
            let query = parseQuery(target)
            let az = Float(query["az"] ?? "42") ?? 42
            let el = Float(query["el"] ?? "24") ?? 24
            let zoom = Float(query["zoom"] ?? "1.0") ?? 1.0
            let mode = Int(query["mode"] ?? "0") ?? 0
            let w = min(1280, max(200, Int(query["w"] ?? "768") ?? 768))
            let h = min(960, max(150, Int(query["h"] ?? "576") ?? 576))

            do {
                let src = try String(contentsOfFile: filePath, encoding: .utf8)
                let prog = try DSLParser.parse(src, file: filePath)
                let (scene, _) = try ParameterSolver.solveIfNeeded(program: prog)
                guard let root = scene.combinedNode else {
                    sendHTTP(fd, status: "500 Error", contentType: "text/plain", body: Data("empty scene".utf8))
                    return
                }
                let ops = SDFCompiler.compile(root)
                let bb = scene.sceneAABB
                let c = bb.center
                let r = max(simd_length(bb.halfSize), 0.05) * 3.0 * zoom
                let azR = az * .pi / 180.0
                let elR = clamp(el, -80, 80) * .pi / 180.0
                let eye = c + Vec3(cos(elR) * sin(azR), -cos(elR) * cos(azR), sin(elR)) * r
                let (pix, _) = try metal.renderFrame(
                    ops: ops, materials: scene.materials, sceneAABB: bb,
                    width: w, height: h, eye: eye, target: c,
                    fovDeg: scene.camera.fov, orthoScale: mode == 2 ? r * 0.45 : 0,
                    mode: mode, spp: 2, studio: scene.renderSettings.studio,
                    hasFloor: mode == 0, customLight: scene.lights.first
                )
                let png = PNGWriter.encodeRGBA(pix, width: w, height: h)
                sendHTTP(fd, status: "200 OK", contentType: "image/png", body: png)
            } catch {
                sendHTTP(fd, status: "500 Error", contentType: "text/plain", body: Data("\(error)".utf8))
            }
            return
        }

        if target.hasPrefix("/diag") {
            do {
                let t0 = monotonicSeconds()
                let src = try String(contentsOfFile: filePath, encoding: .utf8)
                let prog = try DSLParser.parse(src, file: filePath)
                let (scene, solveRep) = try ParameterSolver.solveIfNeeded(program: prog)
                let rep = DiagnosticsEngine.analyzeScene(scene, resolution: 24, solveReport: solveRep, startTime: t0)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try enc.encode(rep)
                sendHTTP(fd, status: "200 OK", contentType: "application/json", body: data)
            } catch {
                sendHTTP(fd, status: "500 Error", contentType: "application/json", body: Data("{\"ok\":false,\"error\":\"\(error)\"}".utf8))
            }
            return
        }

        sendHTTP(fd, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(Self.viewerHTML.utf8))
    }

    private func parseQuery(_ url: String) -> [String: String] {
        guard let q = url.split(separator: "?", maxSplits: 1).dropFirst().first else { return [:] }
        var map: [String: String] = [:]
        for pair in q.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { map[String(kv[0])] = String(kv[1]) }
        }
        return map
    }

    private func sendHTTP(_ fd: Int32, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        _ = header.withCString { write(fd, $0, strlen($0)) }
        body.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress { _ = write(fd, base, body.count) }
        }
    }

    private static let viewerHTML = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <title>solv3d Live Metal Studio</title>
      <style>
        body { margin: 0; background: #0c0f16; color: #e8eef7; font-family: -apple-system, BlinkMacSystemFont, sans-serif; display: flex; height: 100vh; overflow: hidden; }
        #view { flex: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; position: relative; user-select: none; cursor: grab; }
        #view:active { cursor: grabbing; }
        #img { max-width: 96%; max-height: 88%; border-radius: 10px; box-shadow: 0 20px 60px rgba(0,0,0,0.6); }
        #bar { position: absolute; top: 14px; left: 16px; display: flex; gap: 8px; }
        button { background: #1c2433; color: #e8eef7; border: 1px solid #32405a; padding: 6px 12px; border-radius: 6px; cursor: pointer; font-size: 13px; }
        button.active { background: #2d6cdf; border-color: #4f8aff; }
        #side { width: 340px; background: #111622; border-left: 1px solid #222c40; padding: 16px; overflow: auto; font-size: 12px; }
        pre { white-space: pre-wrap; color: #b9c9e2; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 11px; }
      </style>
    </head>
    <body>
      <div id="view">
        <div id="bar">
          <button class="active" onclick="setMode(0, this)">Beauty PBR</button>
          <button onclick="setMode(2, this)">Cross-Section</button>
          <button onclick="setMode(3, this)">Overhang 45°</button>
          <button onclick="refresh()">Refresh</button>
        </div>
        <img id="img" draggable="false" />
      </div>
      <div id="side">
        <h3 style="margin-top:0">solv3d Live Diagnostics</h3>
        <pre id="diag">Loading...</pre>
      </div>
      <script>
        let az = 38, el = 24, zoom = 1.0, mode = 0, dragging = false, lx = 0, ly = 0, busy = false, queued = false;
        const img = document.getElementById('img');
        const view = document.getElementById('view');
        function setMode(m, btn) {
          mode = m;
          document.querySelectorAll('#bar button').forEach(b => b.classList.remove('active'));
          btn.classList.add('active');
          renderFrame();
        }
        async function renderFrame() {
          if (busy) { queued = true; return; }
          busy = true;
          const url = `/frame?az=${az.toFixed(1)}&el=${el.toFixed(1)}&zoom=${zoom.toFixed(2)}&mode=${mode}&w=800&h=600&t=${Date.now()}`;
          img.onload = img.onerror = () => { busy = false; if (queued) { queued = false; renderFrame(); } };
          img.src = url;
        }
        async function refreshDiag() {
          const r = await fetch('/diag');
          document.getElementById('diag').textContent = await r.text();
        }
        function refresh() { renderFrame(); refreshDiag(); }
        view.addEventListener('mousedown', e => { dragging = true; lx = e.clientX; ly = e.clientY; });
        window.addEventListener('mouseup', () => dragging = false);
        window.addEventListener('mousemove', e => {
          if (!dragging) return;
          az += (e.clientX - lx) * 0.6;
          el = Math.max(-75, Math.min(80, el + (e.clientY - ly) * 0.5));
          lx = e.clientX; ly = e.clientY;
          renderFrame();
        });
        view.addEventListener('wheel', e => {
          e.preventDefault();
          zoom = Math.max(0.35, Math.min(3.0, zoom * (1 + e.deltaY * 0.001)));
          renderFrame();
        }, { passive: false });
        refresh();
        setInterval(refresh, 2500);
      </script>
    </body>
    </html>
    """
}

#endif
