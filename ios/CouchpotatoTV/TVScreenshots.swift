#if DEBUG
import Foundation

/// Screenshots in the simulator (CI "Apple TV Screens"): invented sample titles, channels and a
/// programme instead of a provider; `-cpScreen <name>` opens a page. Only in debug builds.
enum TVScreenshots {
    static var screen: String? { UserDefaults.standard.string(forKey: "cpScreen") }

    private static let films = ["Die Stille am Fluss", "Nachtzug nach Lissabon", "Der letzte Sommer", "Sturmfront", "Das Haus am See", "Kurs Nord",
                                "Die Erbin", "Zwischen den Welten", "Funkstille", "Goldrausch im Harz", "Der Uhrmacher", "Blaue Stunde",
                                "Abseits", "Die Expedition", "Leuchtfeuer", "Mitternachtsmarkt", "Zeitsprung", "Die Bäckerei"]
    private static let series = ["Hafenkommissarin", "Familie Brandt", "Die Werkstatt", "Grenzland", "Unter Kollegen", "Das Labor",
                                 "Küstenwache Nord", "Bergdoktorin", "Schulhof", "Die Kanzlei"]
    private static let channels = ["DE: Kanal Eins HD", "DE: Zwei Plus HD", "DE: Sport Live HD", "DE: News 24", "DE: Doku Welt",
                                   "DE: Kino Classic", "DE: Kids TV", "DE: Musik Hits", "DE: Regio West", "AT: Alpen TV", "IT: Canale Sole"]
    private static let shows = ["Nachrichten", "Bundesliga: Topspiel am Abend", "Der Abendkrimi", "Formel 1: Qualifying", "Quiz am Abend",
                                "Natur pur: Der Wald", "Kochduell", "Wetter", "Talk um Neun", "Dokumentation: Die Alpen", "Spielfilm: Kurs Nord", "Magazin"]

    @MainActor static func install(_ model: AppModel) {
        let now = Int64(Date().timeIntervalSince1970)
        var entries: [Entry] = []
        let filmCats = ["Action", "Drama", "Komödie", "Familie"], seriesCats = ["Krimi", "Familie", "Comedy"], liveCats = ["|DE| Vollprogramm", "|DE| Sport & Info", "|AT| |IT| Ausland"]
        for (i, n) in films.enumerated() {
            entries.append(Entry(kind: Entry.movie, itemId: Int64(1000 + i), ext: "mp4", image: "https://picsum.photos/seed/cpm\(i)/400/600", name: n, norm: n.lowercased(),
                                 cat: "m\(i % filmCats.count)", added: now - Int64(i) * 86400, rating: Float(6 + (i * 7 % 30)) / 10, genre: filmCats[i % filmCats.count],
                                 year: String(2016 + i % 10), tmdb: nil))
        }
        for (i, n) in series.enumerated() {
            entries.append(Entry(kind: Entry.series, itemId: Int64(2000 + i), ext: "", image: "https://picsum.photos/seed/cps\(i)/400/600", name: n, norm: n.lowercased(),
                                 cat: "s\(i % seriesCats.count)", added: now - Int64(i) * 43200, rating: Float(7 + (i * 3 % 20)) / 10, genre: seriesCats[i % seriesCats.count],
                                 year: String(2019 + i % 7), tmdb: nil))
        }
        for (i, n) in channels.enumerated() {
            entries.append(Entry(kind: Entry.live, itemId: Int64(3000 + i), ext: "ts", image: nil, name: n, norm: n.lowercased(),
                                 cat: i < 6 ? "l0" : i < 9 ? "l1" : "l2", added: 0, rating: 0, genre: nil, year: nil, tmdb: nil))
        }
        var cats: [Character: [LiveCategory]] = [:]
        cats[Entry.movie] = filmCats.enumerated().map { LiveCategory(id: "m\($0.offset)", name: $0.element) }
        cats[Entry.series] = seriesCats.enumerated().map { LiveCategory(id: "s\($0.offset)", name: $0.element) }
        cats[Entry.live] = liveCats.enumerated().map { LiveCategory(id: "l\($0.offset)", name: $0.element) }
        model.installSampleCatalog(Catalog(entries: entries, categories: cats, fetchedAt: Date(), source: "Beispiel"))

        let live = entries.filter { $0.kind == Entry.live }.map(\.channel)
        for c in live.prefix(6) where !model.isFavorite(c) { model.toggleFavorite(c) }
        for e in entries.filter({ $0.kind == Entry.movie }).prefix(3) where !model.onList(e) { model.toggleList(e) }
        let img = { (s: String) in "https://picsum.photos/seed/\(s)/640/360" }
        model.saveProgress(PlayItem(key: "vod:1001", kind: "movie", streamId: 1001, ext: "mp4", title: films[1], subtitle: "Film · 2017", image: img("w1"), seriesId: nil), position: 3100, duration: 6600)
        model.saveProgress(PlayItem(key: "ep:5003", kind: "episode", streamId: 5003, ext: "mp4", title: series[0], subtitle: "S02 E03 · Ebbe und Flut", image: img("w2"), seriesId: 2000), position: 900, duration: 2700)
        model.saveProgress(PlayItem(key: "vod:1004", kind: "movie", streamId: 1004, ext: "mp4", title: films[4], subtitle: "Film · 2020", image: img("w3"), seriesId: nil), position: 1500, duration: 5900)
        model.saveProgress(PlayItem(key: "ep:5102", kind: "episode", streamId: 5102, ext: "mp4", title: series[3], subtitle: "S01 E02 · Der Pass", image: img("w4"), seriesId: 2003), position: 2000, duration: 2900)

        // programme: half-hour grid from an hour ago to 8 hours ahead
        let slot = (Date().timeIntervalSince1970 / 1800).rounded(.down) * 1800 - 3600
        var map: [String: Int] = [:], ch: [[[Any]]] = []
        for (i, c) in live.enumerated() {
            var t = slot, k = i, list: [[Any]] = []
            while t < slot + 9 * 3600 {
                let len = Double([30, 60, 45, 90, 30, 120][k % 6]) * 60
                var title = shows[(i * 5 + k) % shows.count]
                if i == 2 && k == i + 1 { title = "Bundesliga: Topspiel am Abend" }
                list.append([Int64(t * 1000), Int64((t + len) * 1000), title] as [Any])
                t += len; k += 1
            }
            map[String(c.id)] = ch.count
            ch.append(list)
        }
        let o: [String: Any] = ["map": map, "ch": ch, "report": ["at": Int64(Date().timeIntervalSince1970 * 1000), "source": "beispiel"]]
        if let json = try? JSONSerialization.data(withJSONObject: o), let gz = try? Gzip.compress(json) {
            try? gz.write(to: GuideStore.fileURL, options: .atomic)
            GuideStore.shared.reloadFromDisk()
        }
    }
}
#endif
