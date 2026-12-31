import SwiftUI

/// Suche: films, series and channels (the keyboard of the Apple TV, or dictation on the remote).
struct TVSearch: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var hits: [Character: [Entry]] = [:]
    @State private var searching = false
    /// Last time you were in the search (typed, left it, started a film).
    @State private var touched = Date()
    @ObservedObject private var guide = GuideStore.shared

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
                let shows = query.count >= 3 ? guide.search(query, prefer: Set(model.favorites.map(\.id))) : []
                if !shows.isEmpty { programme(shows) }
                if !searching && query.count >= 2 && hits.values.allSatisfy(\.isEmpty) && shows.isEmpty {
                    Text("Nichts gefunden für „\(query)“").font(.system(size: 28)).foregroundStyle(Theme.muted).padding(.horizontal, TV.pad)
                }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .task { await guide.refresh(from: model.orderedTVs.first) }
        // back after more than 10 minutes (e.g. a whole film later): the search starts empty
        .onAppear { forgetIfOld() }
        .onDisappear { touched = Date() }
        .onChange(of: query) { touched = Date() }
        .onChange(of: model.vod == nil) { _, closed in if closed { forgetIfOld() } else { touched = Date() } }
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

    private func forgetIfOld() {
        if !query.isEmpty && Date().timeIntervalSince(touched) > 600 { query = ""; hits = [:] }
        touched = Date()
    }

    /// AP-2.7/3.5 – shows in the guide, and "… folgen" (reminders by themselves, "Heute live").
    private func programme(_ shows: [GuideStore.Hit]) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        return TVShelf(title: "Im Programm") {
            Button { model.toggleFollow(q) } label: {
                Focused { f in
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: model.isFollowing(q) ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 36))
                        Text(model.isFollowing(q) ? "„\(q)“ folgst du" : "„\(q)“ folgen").font(.system(size: 24, weight: .semibold)).lineLimit(2)
                        Text("Heute live + Erinnerungen").font(.system(size: 19)).opacity(0.7)
                    }
                    .padding(18).frame(width: 300, height: 150, alignment: .topLeading)
                    .foregroundStyle(f ? Theme.onAccent : Theme.text)
                    .background(f ? Theme.accent : Theme.surface)
                    .tvFocusFrame(f)
                }
            }
            .buttonStyle(TVPlain())
            ForEach(shows.prefix(40), id: \.self) { h in
                let c = model.allChannels.first { $0.id == h.channelId }
                let running = h.show.start <= Date() && h.show.stop > Date()
                Button {
                    guard let c else { return }
                    if running { model.startLive([c], at: c, category: "Suche", fullscreen: true) }
                    else if h.show.start > Date() { model.toggleReminder(c, h.show.start, h.show.stop, h.show.title) }
                } label: {
                    Focused { f in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                if let c { ChannelLogo(channel: c, size: 44) }
                                Text(running ? "läuft jetzt" : h.show.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.system(size: 19))
                            }
                            Text(((c.map { model.hasReminder($0.id, h.show.start) } ?? false) ? "⏰ " : "") + h.show.title)
                                .font(.system(size: 22, weight: .semibold)).lineLimit(2)
                            Text(c?.name ?? "").font(.system(size: 18)).opacity(0.7).lineLimit(1)
                        }
                        .padding(18).frame(width: 360, height: 150, alignment: .topLeading)
                        .foregroundStyle(f ? Theme.onAccent : Theme.text)
                        .background(f ? Theme.accent : Theme.surface)
                        .tvFocusFrame(f)
                    }
                }
                .buttonStyle(TVPlain())
            }
        }
    }
}
