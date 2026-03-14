//
//  DirectorServer.swift
//  Textream
//
//  Created by Fatih Kadir Akın on 8.02.2026.
//

import Foundation
import Network

// MARK: - Director State (App → Web)

struct DirectorState: Codable {
    let words: [String]
    let highlightedCharCount: Int
    let totalCharCount: Int
    let isActive: Bool
    let isDone: Bool
    let isListening: Bool
    let fontColor: String
    let cueColor: String
    let lastSpokenText: String
    let audioLevels: [Double]
}

// MARK: - Director Command (Web → App)

struct DirectorCommand: Codable {
    let type: String          // "setText", "updateText", "stop"
    let text: String?
    let readCharCount: Int?
}

// MARK: - Director Server

class DirectorServer {
    private var httpListener: NWListener?
    private var wsListener: NWListener?
    private var wsConnections: [NWConnection] = []
    private var authenticatedConnections: Set<ObjectIdentifier> = []
    private var broadcastTimer: Timer?

    // Connection limit to prevent resource exhaustion (CWE-400)
    private let maxConnections = 5

    // Dedicated queue for broadcasting to avoid blocking the main/UI thread
    private let broadcastQueue = DispatchQueue(label: "com.textream.director.broadcast")
    // Security: shared secret token for WebSocket authentication
    private var authToken: String = ""

    // Content state
    private var words: [String] = []
    private var totalCharCount: Int = 0
    private weak var speechRecognizer: SpeechRecognizer?
    private var contentActive: Bool = false
    private var lastBroadcastState: Data?

    // Callbacks
    var onSetText: ((String) -> Void)?
    var onUpdateText: ((String, Int) -> Void)?
    var onStop: (() -> Void)?

    var httpPort: UInt16 { NotchSettings.shared.directorServerPort }
    var wsPort: UInt16 { httpPort + 1 }
    var isRunning: Bool { httpListener != nil }
    var connectedClients: Int { wsConnections.count }

    // MARK: - Lifecycle

    func start() {
        stop()
        authToken = Self.generateToken()
        startHTTPListener()
        startWSListener()
    }

    func stop() {
        broadcastTimer?.invalidate()
        broadcastTimer = nil

        httpListener?.cancel()
        httpListener = nil
        wsListener?.cancel()
        wsListener = nil

        for conn in wsConnections { conn.cancel() }
        wsConnections.removeAll()
        authenticatedConnections.removeAll()
        contentActive = false
    }

    // MARK: - Content Management

    func showContent(speechRecognizer: SpeechRecognizer, words: [String], totalCharCount: Int) {
        self.speechRecognizer = speechRecognizer
        self.words = words
        self.totalCharCount = totalCharCount
        self.contentActive = true
        startBroadcasting()
    }

    func updateContent(words: [String], totalCharCount: Int) {
        self.words = words
        self.totalCharCount = totalCharCount
    }

    func hideContent() {
        contentActive = false
        broadcastTimer?.invalidate()
        broadcastTimer = nil
        broadcastInactive()
    }

    // MARK: - HTTP Server

    private func startHTTPListener() {
        guard let port = NWEndpoint.Port(rawValue: httpPort) else { return }
        do {
            httpListener = try NWListener(using: .tcp, on: port)
        } catch { return }

        httpListener?.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.httpListener = nil }
        }
        httpListener?.newConnectionHandler = { [weak self] conn in
            self?.handleHTTPConnection(conn)
        }
        httpListener?.start(queue: .main)
    }

    private func handleHTTPConnection(_ conn: NWConnection) {
        conn.start(queue: .main)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self else { conn.cancel(); return }
            guard error == nil else { conn.cancel(); return }

            let response = self.buildHTTPResponse()
            conn.send(content: response, completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
    }

    private func buildHTTPResponse() -> Data {
        let html = Self.generateHTML(wsPort: wsPort, authToken: authToken)
        let body = Data(html.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(header.utf8) + body
    }

    // MARK: - WebSocket Server

    private func startWSListener() {
        guard let port = NWEndpoint.Port(rawValue: wsPort) else { return }
        let params = NWParameters.tcp
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.maximumMessageSize = 4 * 1024 * 1024  // 4MB — large scripts
        params.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        do {
            wsListener = try NWListener(using: params, on: port)
        } catch { return }

        wsListener?.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.wsListener = nil }
        }
        wsListener?.newConnectionHandler = { [weak self] conn in
            self?.handleWSConnection(conn)
        }
        wsListener?.start(queue: .main)
    }

    private func handleWSConnection(_ conn: NWConnection) {
        guard wsConnections.count < maxConnections else {
            conn.cancel()
            return
        }
        conn.start(queue: .main)
        wsConnections.append(conn)
        receiveWSMessage(conn)

        // Auto-disconnect unauthenticated connections after 5 seconds
        let connId = ObjectIdentifier(conn)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            if !self.authenticatedConnections.contains(connId) {
                conn.cancel()
            }
        }

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.wsConnections.removeAll { $0 === conn }
                self?.authenticatedConnections.remove(ObjectIdentifier(conn))
            default: break
            }
        }
    }

    private func receiveWSMessage(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            if error != nil { conn.cancel(); return }
            if let data {
                self?.handleIncomingMessage(data, from: conn)
            }
            self?.receiveWSMessage(conn)
        }
    }

    private func handleIncomingMessage(_ data: Data, from conn: NWConnection) {
        guard let command = try? JSONDecoder().decode(DirectorCommand.self, from: data) else { return }
        let connId = ObjectIdentifier(conn)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            // First message must be authentication
            if !self.authenticatedConnections.contains(connId) {
                if command.type == "auth", command.text == self.authToken {
                    self.authenticatedConnections.insert(connId)
                } else {
                    conn.cancel()
                }
                return
            }

            switch command.type {
            case "setText":
                if let text = command.text {
                    self.onSetText?(text)
                }
            case "updateText":
                if let text = command.text, let readCharCount = command.readCharCount {
                    self.onUpdateText?(text, readCharCount)
                }
            case "stop":
                self.onStop?()
            default:
                break
            }
        }
    }

    // MARK: - Token Generation

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Broadcasting

    private func startBroadcasting() {
        broadcastTimer?.invalidate()
        broadcastTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.broadcastCurrentState()
        }
    }

    private func broadcastCurrentState() {
        guard contentActive, !wsConnections.isEmpty else { return }

        let charCount = speechRecognizer?.recognizedCharCount ?? 0
        let effective = min(charCount, totalCharCount)
        let isDone = totalCharCount > 0 && effective >= totalCharCount

        let state = DirectorState(
            words: words,
            highlightedCharCount: effective,
            totalCharCount: totalCharCount,
            isActive: true,
            isDone: isDone,
            isListening: speechRecognizer?.isListening ?? false,
            fontColor: NotchSettings.shared.fontColorPreset.cssColor,
            cueColor: NotchSettings.shared.cueColorPreset.cssColor,
            lastSpokenText: speechRecognizer?.lastSpokenText ?? "",
            audioLevels: (speechRecognizer?.audioLevels ?? []).map { Double($0) }
        )
        broadcast(state)
    }

    private func broadcastInactive() {
        let state = DirectorState(
            words: [], highlightedCharCount: 0, totalCharCount: 0,
            isActive: false, isDone: false, isListening: false,
            fontColor: "#ffffff", cueColor: "#ffffff", lastSpokenText: "",
            audioLevels: []
        )
        broadcast(state)
    }

    private func broadcast(_ state: DirectorState) {
        guard !wsConnections.isEmpty, let data = try? JSONEncoder().encode(state) else { return }

        // Skip broadcast if state hasn't changed
        if let last = lastBroadcastState, last == data { return }
        lastBroadcastState = data

        let connections = wsConnections.filter { authenticatedConnections.contains(ObjectIdentifier($0)) }
        guard !connections.isEmpty else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "ws", metadata: [meta])

        broadcastQueue.async {
            for conn in connections {
                conn.send(content: data, contentContext: ctx, completion: .idempotent)
            }
        }
    }

    // MARK: - HTML Template

    static func generateHTML(wsPort: UInt16, authToken: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no">
        <meta name="color-scheme" content="dark">
        <title>Textream Director</title>
        <style>
        *{margin:0;padding:0;box-sizing:border-box}
        :root{
          --bg:#1c1d21;--surface:#25262b;--surface2:#2e2f35;--border:#38393f;
          --text:#c8c8cd;--text-bright:#e0e0e5;--text-muted:#8e8e93;--text-dim:#58585d;
          --accent:#e8b730;--accent-dim:rgba(232,183,48,0.12);
          --green:#32d74b;--green-hover:#2bb842;--red:#ff453a;--red-hover:#e03c32;
        }
        html,body{height:100%;overflow:hidden;background:var(--bg);color:var(--text);
          color-scheme:dark;
          font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text','Helvetica Neue',system-ui,sans-serif}
        body{display:flex;flex-direction:column}

        /* Top bar: status */
        #top-bar{flex-shrink:0;background:var(--surface);border-bottom:1px solid var(--border)}
        #status-row{padding:10px 20px;display:flex;align-items:center;gap:10px}
        #status-dot{width:7px;height:7px;border-radius:50%;background:var(--red);flex-shrink:0;
          box-shadow:0 0 5px rgba(255,69,58,0.35)}
        #status-dot.connected{background:var(--green);box-shadow:0 0 5px rgba(50,215,75,0.35)}
        #status-dot.active{background:var(--accent);box-shadow:0 0 6px rgba(232,183,48,0.45);
          animation:pulse-dot 1.5s ease-in-out infinite}
        @keyframes pulse-dot{0%,100%{opacity:1}50%{opacity:0.4}}
        #status-text{font-size:12px;color:var(--text-muted);flex:1}
        #progress-text{font-size:12px;font-weight:600;color:var(--accent);
          font-variant-numeric:tabular-nums}

        /* Gear button */
        #gear-btn{width:40px;height:40px;border:none;border-radius:9px;background:var(--surface2);
          color:var(--text-muted);font-size:18px;cursor:pointer;display:flex;align-items:center;
          justify-content:center;transition:all .15s ease;flex-shrink:0}
        #gear-btn:hover{background:var(--border);color:var(--text)}
        #gear-btn.open{background:var(--accent-dim);color:var(--accent)}

        /* Settings panel overlay */
        #settings-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,0.4);
          z-index:50;opacity:0;transition:opacity .2s ease}
        #settings-overlay.show{display:block;opacity:1}

        /* Settings slide-out panel */
        #settings-panel{position:fixed;top:0;right:0;bottom:0;width:300px;max-width:85vw;
          background:var(--surface);border-left:1px solid var(--border);z-index:51;
          transform:translateX(100%);transition:transform .25s cubic-bezier(0.4,0,0.2,1);
          display:flex;flex-direction:column;overflow-y:auto;
          -webkit-overflow-scrolling:touch}
        #settings-panel.open{transform:translateX(0)}
        .sp-header{padding:20px;border-bottom:1px solid var(--border);
          display:flex;align-items:center;justify-content:space-between}
        .sp-title{font-size:15px;font-weight:700;color:var(--text-bright);letter-spacing:0.02em}
        .sp-close{width:28px;height:28px;border:none;border-radius:7px;background:var(--surface2);
          color:var(--text-muted);font-size:16px;cursor:pointer;display:flex;align-items:center;
          justify-content:center;transition:all .12s ease}
        .sp-close:hover{background:var(--border);color:var(--text)}
        .sp-section{padding:16px 20px}
        .sp-section+.sp-section{border-top:1px solid var(--border)}
        .sp-label{font-size:11px;font-weight:600;color:var(--text-dim);
          text-transform:uppercase;letter-spacing:0.06em;margin-bottom:10px}
        .sp-control{display:flex;align-items:center;gap:8px}
        .sp-slider{-webkit-appearance:none;appearance:none;flex:1;height:4px;
          background:var(--surface2);border-radius:2px;outline:none;cursor:pointer}
        .sp-slider::-webkit-slider-thumb{-webkit-appearance:none;width:16px;height:16px;
          border-radius:50%;background:var(--accent);cursor:pointer;
          box-shadow:0 1px 4px rgba(0,0,0,0.3)}
        .sp-val{font-size:13px;font-weight:600;color:var(--text-muted);min-width:36px;
          text-align:right;font-variant-numeric:tabular-nums;user-select:none}

        /* Color swatches in settings panel */
        .sp-swatches{display:flex;gap:8px;flex-wrap:wrap}
        .sp-swatch{width:28px;height:28px;border-radius:50%;border:2px solid transparent;
          cursor:pointer;transition:all .15s ease;flex-shrink:0;position:relative}
        .sp-swatch:hover{border-color:var(--text-muted);transform:scale(1.1)}
        .sp-swatch.active{border-color:var(--text);box-shadow:0 0 8px rgba(255,255,255,0.1)}
        .sp-swatch-label{font-size:10px;color:var(--text-dim);text-align:center;margin-top:4px}
        .sp-swatch-item{display:flex;flex-direction:column;align-items:center}

        /* Editor area */
        #editor-wrap{flex:1;overflow:hidden;position:relative}
        #editor-container{height:100%;overflow-y:auto;padding:24px 28px;background:var(--bg);
          -webkit-overflow-scrolling:touch}
        #editor-container::-webkit-scrollbar{width:5px}
        #editor-container::-webkit-scrollbar-track{background:transparent}
        #editor-container::-webkit-scrollbar-thumb{background:var(--border);border-radius:3px}

        /* Read portion (locked) */
        #read-text{color:var(--text-dim);-webkit-text-fill-color:var(--text-dim);
          font-weight:400;white-space:pre-wrap;word-wrap:break-word;
          pointer-events:none;user-select:none}
        #read-text:empty{display:none}

        /* Editable portion */
        #edit-text{color:var(--text);-webkit-text-fill-color:var(--text);
          background:transparent;font-weight:400;
          white-space:pre-wrap;word-wrap:break-word;outline:none;
          min-height:60vh;caret-color:var(--accent);letter-spacing:0.01em}
        #edit-text:empty::before{content:attr(data-placeholder);
          color:var(--text-dim);-webkit-text-fill-color:var(--text-dim)}
        #edit-text:focus{color:var(--text-bright);-webkit-text-fill-color:var(--text-bright)}

        /* Force all child elements (browser-inserted spans) to inherit typography */
        #edit-text *,#read-text *{
          font-size:inherit!important;line-height:inherit!important;
          color:inherit!important;-webkit-text-fill-color:inherit!important;
          font-family:inherit!important;font-weight:inherit!important;
          letter-spacing:inherit!important;margin:0!important;padding:0!important}

        /* Divider between read and edit */
        #read-divider{height:1px;
          background:linear-gradient(to right,var(--accent),transparent);
          margin:10px 0;border-radius:1px;display:none;opacity:0.5}
        #read-divider.visible{display:block}

        /* Bottom controls */
        #controls{flex-shrink:0;padding:12px 20px;
          border-top:1px solid var(--border);
          display:flex;align-items:center;gap:10px;background:var(--surface)}
        .ctrl-btn{border:none;border-radius:9px;padding:10px 22px;font-size:13px;
          font-weight:600;cursor:pointer;transition:all .12s ease;
          display:flex;align-items:center;gap:7px;letter-spacing:0.02em}
        #go-btn{background:var(--green);color:#fff}
        #go-btn:hover{background:var(--green-hover);transform:translateY(-1px);
          box-shadow:0 3px 10px rgba(50,215,75,0.25)}
        #go-btn:active{transform:scale(0.97);box-shadow:none}
        #go-btn.running{background:var(--red)}
        #go-btn.running:hover{background:var(--red-hover);
          box-shadow:0 3px 10px rgba(255,69,58,0.25)}
        #go-btn:disabled{opacity:0.4;cursor:not-allowed;transform:none;box-shadow:none}

        /* Waveform */
        #waveform{display:flex;align-items:center;gap:1.5px;height:24px;flex:1;
          justify-content:flex-end}
        .wf{width:2px;background:rgba(255,255,255,.05);border-radius:1px;
          min-height:2px;transition:height .08s ease,background .12s ease;align-self:center}

        /* Mic indicator */
        #mic-indicator{width:28px;height:28px;border-radius:50%;
          background:var(--surface2);display:flex;align-items:center;
          justify-content:center;flex-shrink:0;font-size:12px;
          transition:background .2s ease}
        #mic-indicator.on{background:var(--accent-dim)}

        /* Done overlay */
        #done-overlay{display:none;position:fixed;inset:0;
          background:rgba(28,29,33,0.92);backdrop-filter:blur(20px);-webkit-backdrop-filter:blur(20px);
          flex-direction:column;align-items:center;justify-content:center;gap:16px;z-index:100}
        #done-overlay.show{display:flex}
        #done-overlay .check{width:60px;height:60px;border-radius:50%;background:var(--green);
          display:flex;align-items:center;justify-content:center;
          font-size:30px;color:#fff;animation:pop .4s ease;
          box-shadow:0 6px 20px rgba(50,215,75,0.25)}
        #done-overlay .label{font-size:26px;font-weight:700;color:var(--text);
          animation:fadeUp .4s ease .1s both}
        #done-overlay .reset-btn{margin-top:12px;background:var(--surface2);
          color:var(--text);border:1px solid var(--border);border-radius:9px;padding:9px 22px;
          font-size:13px;font-weight:600;cursor:pointer;transition:all .12s ease}
        #done-overlay .reset-btn:hover{background:var(--border);transform:translateY(-1px)}
        @keyframes pop{0%{transform:scale(0);opacity:0}
          60%{transform:scale(1.15)}100%{transform:scale(1);opacity:1}}
        @keyframes fadeUp{0%{opacity:0;transform:translateY(8px)}
          100%{opacity:1;transform:translateY(0)}}

        @media(max-width:768px){
          #editor-container{padding:16px}
          #controls{padding:10px 14px}
          .ctrl-btn{padding:9px 18px;font-size:13px}
          #status-row{padding:8px 14px}
          #settings-panel{width:280px}
        }
        </style>
        </head>
        <body>

        <div id="top-bar">
          <div id="status-row">
            <div id="status-dot"></div>
            <div id="status-text">Connecting…</div>
            <div id="progress-text"></div>
          </div>
        </div>

        <div id="editor-wrap">
          <div id="editor-container">
            <div id="read-text"></div>
            <div id="read-divider"></div>
            <div id="edit-text" contenteditable="true" data-placeholder="Type or paste your script here…" spellcheck="false"></div>
          </div>
        </div>

        <div id="controls">
          <button id="go-btn" class="ctrl-btn" onclick="toggleGo()">▶ Go</button>
          <div id="waveform"></div>
          <div id="mic-indicator">🎤</div>
          <button id="gear-btn" onclick="toggleSettings()" title="Typography Settings">⚙</button>
        </div>

        <!-- Settings overlay + panel -->
        <div id="settings-overlay" onclick="closeSettings()"></div>
        <div id="settings-panel">
          <div class="sp-header">
            <span class="sp-title">Typography</span>
            <button class="sp-close" onclick="closeSettings()">✕</button>
          </div>
          <div class="sp-section">
            <div class="sp-label">Font Size</div>
            <div class="sp-control">
              <input type="range" class="sp-slider" id="size-slider" min="12" max="28" step="1" value="16" oninput="edSize=+this.value;applyTypo()">
              <span class="sp-val" id="size-val">16px</span>
            </div>
          </div>
          <div class="sp-section">
            <div class="sp-label">Line Height</div>
            <div class="sp-control">
              <input type="range" class="sp-slider" id="line-slider" min="1.2" max="2.6" step="0.1" value="1.8" oninput="edLine=+this.value;applyTypo()">
              <span class="sp-val" id="line-val">1.8</span>
            </div>
          </div>
          <div class="sp-section">
            <div class="sp-label">Paragraph Spacing</div>
            <div class="sp-control">
              <input type="range" class="sp-slider" id="para-slider" min="0" max="24" step="2" value="8" oninput="edPara=+this.value;applyTypo()">
              <span class="sp-val" id="para-val">8px</span>
            </div>
          </div>
          <div class="sp-section">
            <div class="sp-label">Text Color</div>
            <div class="sp-swatches" id="color-group"></div>
          </div>
        </div>

        <div id="done-overlay">
          <div class="check">✓</div>
          <div class="label">Done!</div>
          <button class="reset-btn" onclick="resetAll()">New Script</button>
        </div>

        <script>
        const WSP=\(wsPort),host=location.hostname,AUTH_TOKEN='\(authToken)';
        let ws,rt,isActive=false,isRunning=false,lastReadCount=0;

        /* ---- typography controls ---- */
        const colors=[
          {name:'Warm',c:'#c8c8cd'},
          {name:'Cool',c:'#b0c4d8'},
          {name:'Cream',c:'#d4cfc0'},
          {name:'Mint',c:'#a8d8b0'},
          {name:'Rose',c:'#d4a8b8'},
          {name:'Amber',c:'#d8c090'},
        ];
        let edSize=16,edLine=1.8,edPara=8,edColor=colors[0].c;

        function applyTypo(){
          const editEl=document.getElementById('edit-text');
          const readEl=document.getElementById('read-text');
          const s=editEl.style;
          const r=readEl.style;

          // Font size and line height
          s.fontSize=edSize+'px'; r.fontSize=edSize+'px';
          s.lineHeight=edLine; r.lineHeight=edLine;

          // Paragraph spacing
          const gap=edPara+'px';
          s.paddingBottom=gap; r.paddingBottom=gap;
          document.getElementById('editor-container').style.setProperty('--para-gap',gap);

          // Font color (edit text uses user color, read text stays dimmed)
          s.color=edColor; s.webkitTextFillColor=edColor;

          // Strip any browser-inserted inline styles from child spans
          editEl.querySelectorAll('*').forEach(el=>{el.removeAttribute('style')});

          // Update display values
          document.getElementById('size-val').textContent=edSize+'px';
          document.getElementById('line-val').textContent=edLine.toFixed(1);
          document.getElementById('para-val').textContent=edPara+'px';

          // Sync sliders
          const ss=document.getElementById('size-slider');
          const ls=document.getElementById('line-slider');
          const ps=document.getElementById('para-slider');
          if(ss)ss.value=edSize;
          if(ls)ls.value=edLine;
          if(ps)ps.value=edPara;

          // Save prefs
          try{localStorage.setItem('dir_typo',JSON.stringify({s:edSize,l:edLine,p:edPara,c:edColor}))}catch(e){}
        }

        function setColor(c){
          edColor=c;applyTypo();
          document.querySelectorAll('.sp-swatch').forEach(s=>{
            s.classList.toggle('active',s.dataset.c===c);
          });
        }

        /* ---- settings panel ---- */
        function toggleSettings(){
          const panel=document.getElementById('settings-panel');
          const overlay=document.getElementById('settings-overlay');
          const btn=document.getElementById('gear-btn');
          const isOpen=panel.classList.contains('open');
          if(isOpen){closeSettings()}
          else{panel.classList.add('open');overlay.classList.add('show');btn.classList.add('open')}
        }
        function closeSettings(){
          document.getElementById('settings-panel').classList.remove('open');
          document.getElementById('settings-overlay').classList.remove('show');
          document.getElementById('gear-btn').classList.remove('open');
        }

        // Build color swatches
        const cg=document.getElementById('color-group');
        colors.forEach(c=>{
          const item=document.createElement('div');
          item.className='sp-swatch-item';
          const s=document.createElement('div');
          s.className='sp-swatch'+(c.c===edColor?' active':'');
          s.style.background=c.c;
          s.dataset.c=c.c;
          s.onclick=()=>setColor(c.c);
          const lbl=document.createElement('div');
          lbl.className='sp-swatch-label';
          lbl.textContent=c.name;
          item.appendChild(s);
          item.appendChild(lbl);
          cg.appendChild(item);
        });

        // Restore saved prefs
        try{
          const saved=JSON.parse(localStorage.getItem('dir_typo'));
          if(saved){edSize=saved.s||16;edLine=saved.l||1.8;edPara=saved.p||8;edColor=saved.c||colors[0].c}
        }catch(e){}
        applyTypo();
        // Re-highlight active swatch
        document.querySelectorAll('.sp-swatch').forEach(s=>{
          s.classList.toggle('active',s.dataset.c===edColor);
        });

        /* ---- connection ---- */
        let wsConnected=false;
        function connect(){
          clearTimeout(rt);
          if(ws){try{ws.onclose=null;ws.close()}catch(e){}}
          wsConnected=false;
          const s=new WebSocket('ws://'+host+':'+WSP);
          ws=s;
          s.onopen=()=>{
            s.send(JSON.stringify({type:'auth',text:AUTH_TOKEN}));
            wsConnected=true;
            document.getElementById('status-dot').className='connected';
            document.getElementById('status-text').textContent='Connected';
          };
          s.onmessage=e=>{try{handleState(JSON.parse(e.data))}catch(x){console.error(x)}};
          s.onclose=()=>{
            if(ws!==s)return; // stale connection
            wsConnected=false;
            document.getElementById('status-dot').className='';
            document.getElementById('status-text').textContent='Reconnecting…';
            rt=setTimeout(connect,1500);
          };
          s.onerror=()=>{s.close()};
        }

        function send(obj){
          if(ws&&ws.readyState===1&&wsConnected){
            ws.send(JSON.stringify(obj));
            return true;
          }
          return false;
        }

        /* ---- state handler ---- */
        function handleState(s){
          const doneEl=document.getElementById('done-overlay');

          if(!s.isActive){
            isActive=false;
            isRunning=false;
            updateGoButton();
            document.getElementById('status-dot').className='connected';
            document.getElementById('progress-text').textContent='';
            return;
          }

          if(s.isDone){
            doneEl.classList.add('show');
            isRunning=false;
            updateGoButton();
            return;
          }
          doneEl.classList.remove('show');

          isActive=true;
          isRunning=true;
          updateGoButton();

          document.getElementById('status-dot').className='active';

          // Update progress
          const pct=s.totalCharCount>0?Math.round(s.highlightedCharCount/s.totalCharCount*100):0;
          document.getElementById('progress-text').textContent=pct+'%';

          // Update read boundary
          lastReadCount=s.highlightedCharCount;
          updateReadBoundary(s.highlightedCharCount);

          // Waveform
          const wf=document.getElementById('waveform'),
                lv=s.audioLevels||[];
          while(wf.children.length<lv.length){
            const b=document.createElement('div');b.className='wf';wf.appendChild(b)}
          for(let i=0;i<wf.children.length;i++){
            const l=i<lv.length?lv[i]:0;
            wf.children[i].style.height=Math.max(2,l*24)+'px';
            wf.children[i].style.background=l>0.05?'rgba(232,183,48,0.6)':'rgba(255,255,255,0.06)';
          }

          // Mic indicator
          document.getElementById('mic-indicator').className=s.isListening?'on':'';
        }

        /* ---- read boundary ---- */
        function getText(el){
          return (el.innerText||el.textContent||'').replace(/\\n/g,' ');
        }
        function getFullText(){
          const readEl=document.getElementById('read-text');
          const editEl=document.getElementById('edit-text');
          return getText(readEl)+getText(editEl);
        }

        function updateReadBoundary(charCount){
          if(charCount<=0)return;
          const fullText=getFullText();
          if(charCount>fullText.length)charCount=fullText.length;

          const readPart=fullText.substring(0,charCount);
          const editPart=fullText.substring(charCount);

          const readEl=document.getElementById('read-text');
          const editEl=document.getElementById('edit-text');
          const divider=document.getElementById('read-divider');

          readEl.textContent=readPart;
          divider.classList.toggle('visible',readPart.length>0);

          // Only update edit if content actually changed (preserve cursor)
          if(editEl.textContent!==editPart){
            editEl.textContent=editPart;
          }
        }

        /* ---- go/stop ---- */
        function toggleGo(){
          if(isRunning){
            send({type:'stop'});
            isRunning=false;
            updateGoButton();
          } else {
            const fullText=getFullText();
            if(!fullText.trim()){
              document.getElementById('status-text').textContent='No text to send';
              return;
            }
            try{localStorage.setItem('dir_text',JSON.stringify(fullText))}catch(e){}
            if(!send({type:'setText',text:fullText})){
              document.getElementById('status-text').textContent='Not connected — reconnecting…';
              connect();
              // Retry after reconnection
              setTimeout(()=>{
                if(send({type:'setText',text:fullText})){
                  isRunning=true;
                  updateGoButton();
                } else {
                  document.getElementById('status-text').textContent='Connection failed. Reload the page.';
                }
              },2000);
              return;
            }
            isRunning=true;
            updateGoButton();
          }
        }

        function updateGoButton(){
          const btn=document.getElementById('go-btn');
          btn.disabled=!wsConnected;
          if(isRunning){
            btn.textContent='⏹ Stop';
            btn.classList.add('running');
          } else {
            btn.textContent=wsConnected?'▶ Go':'⏳ Connecting…';
            btn.classList.remove('running');
          }
        }

        /* ---- live edit ---- */
        let editDebounce=null,saveDebounce=null;
        document.getElementById('edit-text').addEventListener('input',function(){
          // Persist text for reload
          clearTimeout(saveDebounce);
          saveDebounce=setTimeout(()=>{
            try{localStorage.setItem('dir_text',JSON.stringify(getFullText()))}catch(e){}
          },500);

          if(!isRunning)return;
          clearTimeout(editDebounce);
          editDebounce=setTimeout(()=>{
            const fullText=getFullText();
            send({type:'updateText',text:fullText,readCharCount:lastReadCount});
          },300);
        });

        /* ---- reset ---- */
        function resetAll(){
          document.getElementById('done-overlay').classList.remove('show');
          document.getElementById('read-text').textContent='';
          document.getElementById('edit-text').textContent='';
          document.getElementById('read-divider').classList.remove('visible');
          document.getElementById('progress-text').textContent='';
          isRunning=false;
          isActive=false;
          lastReadCount=0;
          updateGoButton();
          try{localStorage.removeItem('dir_text')}catch(e){}
        }

        // Init waveform
        const wfInit=document.getElementById('waveform');
        for(let i=0;i<20;i++){const b=document.createElement('div');
          b.className='wf';b.style.height='2px';wfInit.appendChild(b)}

        // Restore saved text from previous session
        try{
          const saved=JSON.parse(localStorage.getItem('dir_text'));
          if(saved){document.getElementById('edit-text').textContent=saved}
        }catch(e){}

        // Watch for browser-inserted spans with inline styles and strip them
        const editObs=new MutationObserver(muts=>{
          for(const m of muts){
            if(m.type==='childList'){
              m.addedNodes.forEach(n=>{
                if(n.nodeType===1&&n.tagName!=='BR')n.removeAttribute('style');
              });
            }
          }
        });
        editObs.observe(document.getElementById('edit-text'),{childList:true,subtree:true});

        // Intercept paste to strip formatting
        document.getElementById('edit-text').addEventListener('paste',function(e){
          e.preventDefault();
          const text=e.clipboardData.getData('text/plain');
          document.execCommand('insertText',false,text);
        });

        connect();
        </script>
        </body>
        </html>
        """
    }
}
