import SwiftUI
import WebKit

/// Plays a trailer with the official YouTube player (docs/player/trailer.html, the same page the
/// TV apps use). The page gets its GitHub Pages address as base URL, so YouTube sees a referrer –
/// without one it refuses ("Fehler 153"). Not embeddable or nothing plays → YouTube opens instead.
struct TrailerPlayer: View {
    let id: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var started = false
    @State private var done = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            TrailerWeb(id: id, title: title) { ev in
                switch ev {
                case "playing": started = true
                case "ended": dismiss()
                case "error": started ? dismiss() : fallback()
                default: break
                }
            }
            .ignoresSafeArea(edges: .horizontal)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.black.opacity(0.55), in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Schließen")
        }
        .task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !started { fallback() }
        }
    }

    private func fallback() {
        guard !done else { return }
        done = true
        dismiss()
        if let url = URL(string: "https://www.youtube.com/watch?v=\(id)") { openURL(url) }
    }
}

private struct TrailerWeb: UIViewRepresentable {
    let id: String
    let title: String
    let onEvent: (String) -> Void

    static let base = URL(string: "https://gianlucako95.github.io/Couchpotato/player/trailer.html")!

    func makeCoordinator() -> Coordinator { Coordinator(onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "cp")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        let start: [String: Any] = ["id": id, "title": title, "controls": 1]
        if let url = Bundle.main.url(forResource: "trailer", withExtension: "html"),
           var html = try? String(contentsOf: url, encoding: .utf8),
           let json = try? JSONSerialization.data(withJSONObject: start),
           let js = String(data: json, encoding: .utf8) {
            html = html.replacingOccurrences(of: "/*CP_INIT*/", with: "window.CP_START=\(js);")
            web.loadHTMLString(html, baseURL: Self.base)
        } else {
            DispatchQueue.main.async { onEvent("error") }
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "cp")
        uiView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onEvent: (String) -> Void
        init(_ onEvent: @escaping (String) -> Void) { self.onEvent = onEvent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let s = message.body as? String, let d = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let ev = o["ev"] as? String else { return }
            DispatchQueue.main.async { self.onEvent(ev) }
        }
    }
}
