import SwiftUI

/// Film / series page like on Fire TV: picture top right, title, facts, the actions, description;
/// series with seasons and the episodes as a row.
struct TVDetail: View {
    @EnvironmentObject private var model: AppModel
    let entry: Entry
    @State private var movie: MovieInfo?
    @State private var series: SeriesInfo?
    @State private var error: String?
    @State private var loading = false
    @State private var season = 1
    @FocusState private var playFocused: Bool
    @State private var hadPlayFocus = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: movie?.backdrop ?? series?.cover ?? entry.image, large: false)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    Text(entry.name).font(.system(size: 64, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2).frame(maxWidth: 1100, alignment: .leading)
                    if !facts.isEmpty { Text(facts).font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.muted) }
                    actions.focusSection()
                    if let plot = movie?.plot ?? series?.plot {
                        Text(plot).font(.system(size: 26)).foregroundStyle(Theme.text.opacity(0.9)).lineLimit(6).frame(maxWidth: 1000, alignment: .leading)
                    }
                    credits
                    if entry.kind == Entry.series { episodes }
                    if let error { Text(error).font(.system(size: 24)).foregroundStyle(Theme.error) }
                }
                .padding(.horizontal, TV.pad).padding(.top, 120).padding(.bottom, 80)
            }
            .scrollClipDisabled()
        }
        .background(Theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .defaultFocus($playFocused, true)
        .onChange(of: playFocused) { _, f in if f { hadPlayFocus = true } }
        .task {
            await load()
            // the page rebuilds once the details are there: back to "Abspielen" – unless you moved on
            for _ in 0..<8 {
                if hadPlayFocus && !playFocused { break }
                if !playFocused { playFocused = true }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    private var facts: String {
        var parts = [entry.year ?? series?.year, entry.genre ?? movie?.genre ?? series?.genre, movie?.duration].compactMap { $0 }.filter { !$0.isEmpty }
        if entry.rating > 0 { parts.append(String(format: "★ %.1f", entry.rating)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 22) {
            if entry.kind == Entry.movie {
                let p = model.progress("vod:\(entry.itemId)")
                TVActionButton(label: p.map { $0.position > 10 ? "Weiterschauen ab \(tvClock($0.position))" : "Abspielen" } ?? "Abspielen", icon: "play.fill", primary: true) {
                    model.playMovie(entry)
                }
                .focused($playFocused)
                if let p, p.position > 10 {
                    TVActionButton(label: "Von vorne", icon: "arrow.counterclockwise") { model.play(p.item, from: 0) }
                }
            } else if let s = series, let next = nextEpisode(s) {
                TVActionButton(label: String(format: "Staffel %d, Folge %d", next.season, next.number), icon: "play.fill", primary: true) {
                    model.playEpisode(next, of: s)
                }
                .focused($playFocused)
            }
            TVActionButton(label: model.onList(entry) ? "Auf meiner Liste" : "Meine Liste", icon: model.onList(entry) ? "checkmark" : "plus") {
                model.toggleList(entry)
            }
            if entry.kind == Entry.movie && movie == nil && model.client != nil {
                TVActionButton(label: loading ? "Lädt …" : "Beschreibung laden", icon: "text.alignleft") { Task { await loadMovieDetails() } }
            }
        }
    }

    @ViewBuilder private var credits: some View {
        let rows: [(String, String?)] = [("Regie", movie?.director), ("Mit", movie?.cast ?? series?.cast)]
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.filter { $0.1?.isEmpty == false }, id: \.0) { r in
                (Text(r.0 + "  ").foregroundStyle(Theme.faint) + Text(r.1 ?? "").foregroundStyle(Theme.muted)).font(.system(size: 22)).lineLimit(1)
            }
        }
        .frame(maxWidth: 1100, alignment: .leading)
    }

    @ViewBuilder private var episodes: some View {
        if let s = series {
            if s.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(s.seasons, id: \.self) { n in TVPill(label: "Staffel \(n)", selected: n == season) { season = n } }
                    }
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
                .focusSection()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: TV.gap) {
                    ForEach(s.episodes.filter { $0.season == season }) { e in episodeTile(e, s) }
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
            .focusSection()
        } else if error == nil {
            ProgressView().padding(.top, 20)
        }
    }

    private func episodeTile(_ e: Episode, _ s: SeriesInfo) -> some View {
        let p = model.progress("ep:\(e.id)")
        return Button { model.playEpisode(e, of: s) } label: {
            Focused { f in
                VStack(alignment: .leading, spacing: 10) {
                    RemoteImage(url: e.image ?? s.cover) {
                        Theme.surface.overlay(Text("\(e.number)").font(.system(size: 40, weight: .bold)).foregroundStyle(Theme.muted))
                    }
                    .frame(width: 360, height: 203)
                    .overlay(alignment: .bottom) { if let p, p.fraction > 0 { TVProgressLine(fraction: p.fraction) } }
                    .tvFocusFrame(f, zoom: false)
                    Text("\(e.number). \(e.title)").font(.system(size: 22, weight: f ? .semibold : .regular)).foregroundStyle(f ? Theme.text : Theme.muted)
                        .lineLimit(2).frame(width: 360, alignment: .leading)
                    if e.duration > 0 { Text("\(e.duration / 60) Min.").font(.system(size: 19)).foregroundStyle(Theme.faint) }
                }
                .tvLift(f)
            }
        }
        .buttonStyle(TVPlain())
    }

    /// Like the TVs: the episode last watched, or the one after it once finished; otherwise the first.
    private func nextEpisode(_ s: SeriesInfo) -> Episode? {
        let watched = s.episodes.compactMap { e in model.progress("ep:\(e.id)").map { (e, $0) } }.max { $0.1.updatedAt < $1.1.updatedAt }
        guard let w = watched else { return s.episodes.first }
        let (e, p) = w
        if p.upNext || AppModel.isFinished(p.position, p.duration) {
            if let i = s.episodes.firstIndex(of: e), i + 1 < s.episodes.count { return s.episodes[i + 1] }
        }
        return e
    }

    private func load() async {
        if entry.kind == Entry.movie {
            movie = await model.titles.cachedMovie(entry.itemId, tv: model.orderedTVs.first)
        } else {
            do {
                let s = try await model.titles.series(entry, tv: model.orderedTVs.first, client: model.client)
                series = s
                season = nextEpisode(s)?.season ?? s.seasons.first ?? 1
            } catch { self.error = error.localizedDescription }
        }
    }

    /// ONE request to the provider, only on demand – kept for good afterwards.
    private func loadMovieDetails() async {
        guard let client = model.client, !loading else { return }
        loading = true
        defer { loading = false }
        do { movie = try await model.titles.loadMovie(entry.itemId, client: client) } catch { model.notice = error.localizedDescription }
    }
}
