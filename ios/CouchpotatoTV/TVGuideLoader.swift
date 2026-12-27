import Foundation

/// The Apple TV's own programme guide, for when no Couchpotato TV is in the Wi-Fi to hand its over –
/// built like the Fire TV's: the provider's xmltv.php (one request, in the background budget, at most
/// once a day, after a failure again in 3 hours) plus epgshare01 for German channels as a backup
/// (costs the provider nothing). Channels are matched by name; the result is stored in the same
/// format as the TV's guide, so GuideStore reads it the same way.
enum TVGuideLoader {
    static let extraURL = URL(string: "https://epgshare01.online/epgshare01/epg_ripper_DE1.xml.gz")!
    private static let thin = 20
    private static let triedKey = "cp.tvguide.tried"

    /// Daily, when the guide is older than a day and no TV handed one over.
    @MainActor
    static func refreshIfDue(_ model: AppModel, manual: Bool = false) async {
        guard Prefs.loadEpg, let login = model.login else { return }
        let guide = GuideStore.shared
        if !manual {
            if let at = guide.loadedAt, Date().timeIntervalSince(at) < 24 * 3600 { return }
            let tried = UserDefaults.standard.double(forKey: triedKey)
            if tried > 0, Date().timeIntervalSince1970 - tried < 3 * 3600 { return }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: triedKey)
        let channels = model.catalog.entries.filter { $0.kind == Entry.live }.map { ($0.itemId, $0.provName ?? $0.name) }
        guard !channels.isEmpty else { return }
        var client = XtreamClient(login: login)
        client.background = !manual
        let own = try? await client.xmltvRaw()
        let extra = try? await URLSession.shared.data(from: extraURL).0
        let ok = await Task.detached(priority: .utility) { build(own: own, extra: extra, channels: channels) }.value
        if ok { guide.reloadFromDisk() }
        if manual { model.notice = ok ? "Programm geladen" : "Programm konnte nicht geladen werden" }
    }

    // MARK: building

    private struct Guide { var ids: [String] = []; var names: [[String]] = []; var shows: [[(Double, Double, String)]] = [] }

    private static func build(own: Data?, extra: Data?, channels: [(Int64, String)]) -> Bool {
        let a = own.flatMap { parse(unzip($0)) }
        let b = extra.flatMap { parse(unzip($0)) }
        guard a != nil || b != nil else { return false }
        let la = a.map(lookup), lb = b.map(lookup)
        let offset = a?.ids.count ?? 0
        var map: [String: Int] = [:]
        for (id, name) in channels {
            let key = clean(name)
            let mine = la?[key].flatMap { a!.shows[$0].isEmpty ? nil : $0 }
            let other = lb?[key].flatMap { b!.shows[$0].isEmpty ? nil : $0 }
            let ownCount = mine.map { a!.shows[$0].count } ?? 0, otherCount = other.map { b!.shows[$0].count } ?? 0
            if let mine, other == nil || ownCount >= thin || ownCount >= otherCount { map[String(id)] = mine }
            else if let other { map[String(id)] = offset + other }
        }
        let all = (a?.shows ?? []) + (b?.shows ?? [])
        let ch: [[[Any]]] = all.map { l in l.map { [Int64($0.0), Int64($0.1), $0.2] as [Any] } }
        let o: [String: Any] = ["map": map, "ch": ch, "report": ["at": Int64(Date().timeIntervalSince1970 * 1000), "source": "appletv"]]
        guard let json = try? JSONSerialization.data(withJSONObject: o), let gz = try? Gzip.compress(json) else { return false }
        return (try? gz.write(to: GuideStore.fileURL, options: .atomic)) != nil
    }

    private static func unzip(_ d: Data) -> Data { d.starts(with: [0x1f, 0x8b]) ? (Gzip.decompress(d) ?? Data()) : d }

    /// Cleaned name → channel index; the same name twice: the one with more shows wins.
    private static func lookup(_ g: Guide) -> [String: Int] {
        var m: [String: Int] = [:]
        for i in g.ids.indices {
            for key in ([g.ids[i]] + g.names[i]).map(clean) where key.count >= 2 {
                if let old = m[key], g.shows[old].count >= g.shows[i].count { continue }
                m[key] = i
            }
        }
        return m
    }

    private static func parse(_ data: Data) -> Guide? {
        guard !data.isEmpty else { return nil }
        let p = XMLParser(data: data)
        let d = Delegate()
        p.delegate = d
        guard p.parse() || !d.guide.ids.isEmpty else { return nil }
        var g = d.guide
        g.shows = g.shows.map { l in
            var seen = Set<Double>()
            return l.sorted { $0.0 < $1.0 }.filter { seen.insert($0.0).inserted }
        }
        return g
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var guide = Guide()
        private var index: [String: Int] = [:]
        private var curChannel: Int?
        private var prog: (Int, Double, Double)?
        private var text = ""
        private var inName = false, inTitle = false, haveTitle = false
        private let keepFrom = Date().timeIntervalSince1970 * 1000 - 6 * 3_600_000
        private let fmt: DateFormatter = {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMddHHmmss Z"; return f
        }()

        private func channelIndex(_ id: String) -> Int {
            if let i = index[id] { return i }
            guide.ids.append(id); guide.names.append([]); guide.shows.append([])
            index[id] = guide.ids.count - 1
            return guide.ids.count - 1
        }

        private func time(_ v: String?) -> Double? {
            guard var t = v?.trimmingCharacters(in: .whitespaces), t.count >= 14 else { return nil }
            if t.count == 14 { t += " +0000" }
            else if t[t.index(t.startIndex, offsetBy: 14)] != " " { t = String(t.prefix(14)) + " " + t.dropFirst(14).trimmingCharacters(in: .whitespaces) }
            return fmt.date(from: t).map { $0.timeIntervalSince1970 * 1000 }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            switch name {
            case "channel": if let id = a["id"] { curChannel = channelIndex(id) }
            case "display-name": inName = curChannel != nil; text = ""
            case "programme":
                if let ch = a["channel"], let s = time(a["start"]), let e = time(a["stop"]), e > keepFrom { prog = (channelIndex(ch), s, e) } else { prog = nil }
                haveTitle = false
            case "title": inTitle = prog != nil && !haveTitle; text = ""
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { if inName || inTitle { text += string } }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "display-name":
                if inName, let c = curChannel { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { guide.names[c].append(t) } }
                inName = false
            case "channel": curChannel = nil
            case "title":
                if inTitle, let p = prog {
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { guide.shows[p.0].append((p.1, p.2, t)); haveTitle = true }
                }
                inTitle = false
            case "programme": prog = nil
            default: break
            }
        }
    }

    // MARK: names – the same rules as the Fire TV (only for matching, names stay as they are)

    private static let superscript = try! NSRegularExpression(pattern: "[ᴴᴰʰᵈᴿᴬᵂᵁˢᴴ]+")
    private static let domain = try! NSRegularExpression(pattern: #"\.(de|at|ch|tv|com|uk|it|fr|tr|nl|be|pl|es)$"#, options: .caseInsensitive)
    private static let prefix = try! NSRegularExpression(pattern: #"^\s*(\|[^|]{1,12}\||\[[^\]]{1,12}]|\([^)]{1,12}\)|[A-Z]{2,3}\s*[:|▎•]\s*|[A-Z]{2,3}\s+-\s+)"#)
    private static let brackets = try! NSRegularExpression(pattern: #"\([^)]*\)|\[[^\]]*]"#)
    private static let tags = try! NSRegularExpression(pattern: #"\b(uhd|fhd|hd|sd|4k|8k|hevc|h\.?265|h\.?264|raw|backup|vip|50fps|60fps|1080p|720p)\b"#)

    static func clean(_ raw: String) -> String {
        func rep(_ r: NSRegularExpression, _ s: String, _ with: String) -> String {
            r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
        }
        var s = rep(superscript, raw, " ").trimmingCharacters(in: .whitespaces)
        s = rep(domain, s, "")
        s = rep(prefix, s, "")
        s = s.lowercased().replacingOccurrences(of: "ä", with: "a").replacingOccurrences(of: "ö", with: "o")
            .replacingOccurrences(of: "ü", with: "u").replacingOccurrences(of: "ß", with: "ss")
        s = rep(tags, rep(brackets, s, " "), " ")
        return String(s.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "+" }.map(Character.init))
    }
}
