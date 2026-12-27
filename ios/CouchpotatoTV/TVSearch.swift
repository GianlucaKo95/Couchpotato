import SwiftUI

/// Suche: films, series and channels (the keyboard of the Apple TV, or dictation on the remote).
struct TVSearch: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var hits: [Character: [Entry]] = [:]
    @State private var searching = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 30) {
                TextField("Filme, Serien, Sender …", text: $query)
                    .font(.system(size: 32))
                    .frame(maxWidth: 900)
                    .padding(.horizontal, TV.pad)
                    .focusSection()
                if let m = hits[Entry.movie], !m.isEmpty {
                    TVShelf(title: "Filme") { ForEach(m) { e in TVPosterTile(entry: e) } }
                }
                if let s = hits[Entry.series], !s.isEmpty {
                    TVShelf(title: "Serien") { ForEach(s) { e in TVPosterTile(entry: e) } }
                }
                if let l = hits[Entry.live], !l.isEmpty {
                    let channels = l.map(\.channel)
                    TVShelf(title: "Sender") {
                        ForEach(channels) { c in
                            TVChannelTile(channel: c) { model.startLive(channels, at: c, category: "Suche", fullscreen: true) }
                        }
                    }
                }
                if !searching && query.count >= 2 && hits.values.allSatisfy(\.isEmpty) {
                    Text("Nichts gefunden für „\(query)“").font(.system(size: 28)).foregroundStyle(Theme.muted).padding(.horizontal, TV.pad)
                }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .task(id: query) {
            guard query.count >= 2 else { hits = [:]; return }
            searching = true
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let catalog = model.catalog, allowed = model.searchFilter(), q = query
            let result = await Task.detached(priority: .userInitiated) { catalog.search(q, allowed: allowed) }.value
            guard !Task.isCancelled else { return }
            hits = result
            searching = false
        }
    }
}
