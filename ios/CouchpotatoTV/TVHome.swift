import SwiftUI

/// Start like on Fire TV: the info area of the focused tile with its picture in the top right,
/// below the rows Weiterschauen · Meine Liste · Live-TV – Favoriten · Heute live · Für dich · Neue Filme · Neue Serien.
struct TVHome: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var guide = GuideStore.shared
    @State private var hero = Hero()

    struct Hero: Equatable {
        var title = ""
        var line = ""
        var text = ""
        var image: String?
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: hero.image)
            VStack(alignment: .leading, spacing: 0) {
                heroText.frame(height: 250, alignment: .topLeading)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 34) { rows }
                        .padding(.bottom, 80)
                }
                .scrollClipDisabled()
            }
        }
        .task { await guide.refresh(from: model.orderedTVs.first); model.followReminders() }
        .onAppear { if hero.title.isEmpty { setDefaultHero() } }
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(hero.title).font(.system(size: 54, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
            if !hero.line.isEmpty { Text(hero.line).font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1) }
            if !hero.text.isEmpty { Text(hero.text).font(.system(size: 24)).foregroundStyle(Theme.muted).lineLimit(3).frame(maxWidth: 900, alignment: .leading) }
        }
        .padding(.horizontal, TV.pad).padding(.top, 30)
        .animation(.easeOut(duration: 0.2), value: hero)
    }

    @ViewBuilder private var rows: some View {
        let cont = model.continueWatching
        if !cont.isEmpty {
            TVShelf(title: "Weiterschauen") {
                ForEach(cont) { e in
                    TVContinueTile(entry: e, onFocus: { show(e) }) { model.resume(e) }
                        .contextMenu {
                            Button("Aus „Weiterschauen“ entfernen", role: .destructive) { model.hideContinue(e) }
                        }
                }
            }
        }
        let mine = model.myList
        if !mine.isEmpty {
            TVShelf(title: "Meine Liste") { ForEach(mine) { e in TVPosterTile(entry: e, onFocus: show) } }
        }
        if model.client != nil || model.household.linked {
            let favs = model.favorites.isEmpty ? model.recent : model.favorites
            if !favs.isEmpty {
                TVShelf(title: model.favorites.isEmpty ? "Live-TV – zuletzt gesehen" : "Live-TV – Favoriten") {
                    ForEach(favs) { c in
                        TVChannelTile(channel: c, now: nowTitle(c), onFocus: { show(c) }) {
                            model.startLive(favs, at: c, category: "Favoriten", fullscreen: true)
                        }
                    }
                }
            }
            let mineFollow = model.follows
            let today = guide.matching(mineFollow.isEmpty ? AppModel.followDefaults : mineFollow, prefer: Set(model.favorites.map(\.id)))
            if !today.isEmpty {
                TVShelf(title: mineFollow.isEmpty ? "Heute live · Sport" : "Heute live") {
                    ForEach(today, id: \.self) { h in todayTile(h) }
                }
            }
        }
        let forYou = model.forYou
        if !forYou.items.isEmpty {
            TVShelf(title: "Für dich", hint: forYou.personal ? nil : "Beliebt in deiner Mediathek") {
                ForEach(forYou.items) { e in TVPosterTile(entry: e, onFocus: show) }
            }
        }
        let films = model.newest(Entry.movie)
        if !films.isEmpty { TVShelf(title: "Neue Filme") { ForEach(films) { e in TVPosterTile(entry: e, onFocus: show) } } }
        let series = model.newest(Entry.series)
        if !series.isEmpty { TVShelf(title: "Neue Serien") { ForEach(series) { e in TVPosterTile(entry: e, onFocus: show) } } }
        if cont.isEmpty && films.isEmpty && series.isEmpty && model.favorites.isEmpty {
            Text(model.loadingCatalog ? "Die Mediathek wird geladen …" : "Noch nichts da – unter Einstellungen den IPTV-Zugang eintragen oder mit dem Haushalt verbinden.")
                .font(.system(size: 28)).foregroundStyle(Theme.muted).padding(.horizontal, TV.pad)
        }
    }

    private func todayTile(_ h: GuideStore.Hit) -> some View {
        let c = model.allChannels.first { $0.id == h.channelId }
        let running = h.show.start <= Date()
        let reminded = c.map { model.hasReminder($0.id, h.show.start) } ?? false
        let when = running ? "läuft jetzt" : h.show.start.formatted(date: .omitted, time: .shortened)
        return Button {
            guard let c else { return }
            if running { model.startLive([c], at: c, category: "Heute live", fullscreen: true) }
            else { model.toggleReminder(c, h.show.start, h.show.stop, h.show.title) }
        } label: {
            Focused(onFocus: { hero = Hero(title: h.show.title, line: "\(when) · \(c?.name ?? "")", text: running ? "OK: einschalten" : (reminded ? "Erinnerung ist gesetzt · OK: entfernen" : "OK: erinnern"), image: nil) }) { f in
                HStack(spacing: 18) {
                    if let c { ChannelLogo(channel: c, size: 72) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text((reminded ? "⏰ " : "") + h.show.title).font(.system(size: 24, weight: .semibold)).lineLimit(2).foregroundStyle(Theme.text)
                        Text("\(when) · \(c?.name ?? "")").font(.system(size: 20)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(18)
                .frame(width: 460, height: 130, alignment: .leading)
                .background(Theme.surface)
                .tvFocusFrame(f)
            }
        }
        .buttonStyle(TVPlain())
    }

    private func nowTitle(_ c: LiveChannel) -> String? {
        guide.shows(for: c.id).first { $0.start <= Date() && $0.stop > Date() }?.title
    }

    private func show(_ e: Entry) {
        let facts = [e.year, e.genre].compactMap { $0 } + (e.rating > 0 ? [String(format: "★ %.1f", e.rating)] : [])
        hero = Hero(title: e.name, line: (e.kind == Entry.series ? "Serie" : "Film") + (facts.isEmpty ? "" : " · " + facts.joined(separator: " · ")), text: "", image: e.image)
        if e.kind == Entry.movie {
            let id = e.itemId
            Task {
                if let info = await model.titles.cachedMovie(id, tv: model.orderedTVs.first), hero.title == e.name {
                    hero.text = info.plot ?? ""
                    if let b = info.backdrop { hero.image = b }
                }
            }
        }
    }

    private func show(_ p: ProgressEntry) {
        let left = max(p.duration - p.position, 0)
        hero = Hero(title: p.item.title, line: [p.item.subtitle, p.upNext ? "Nächste Folge" : (p.duration > 0 ? "noch \(Int(left / 60)) Min." : nil)].compactMap { $0 }.joined(separator: " · "),
                    text: "", image: p.item.image)
    }

    private func show(_ c: LiveChannel) {
        let shows = guide.shows(for: c.id).filter { $0.stop > Date() }
        let now = shows.first, next = shows.dropFirst().first
        hero = Hero(title: c.name, line: now.map { "Jetzt: \($0.title)" } ?? "Live-TV",
                    text: next.map { "Danach \($0.start.formatted(date: .omitted, time: .shortened)): \($0.title)" } ?? "", image: nil)
    }

    private func setDefaultHero() {
        if let p = model.continueWatching.first { show(p) }
        else { hero = Hero(title: "Hallo \(model.profile.name)", line: "Was schauen wir heute?", text: "", image: nil) }
    }
}
