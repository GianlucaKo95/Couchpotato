import SwiftUI

/// Roadmap AP-2.4 – the TV-Guide on the iPhone. The programme comes from a TV of the household in
/// the same Wi-Fi (the TV's own matched guide, `/guide`), so the iPhone asks the provider nothing.
@MainActor
final class GuideStore: ObservableObject {
    static let shared = GuideStore()
    struct Show: Hashable { let start: Date; let stop: Date; let title: String }
    struct Hit: Hashable { let channelId: Int64; let show: Show }

    @Published private(set) var loadedAt: Date?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var map: [Int64: Int] = [:]
    private var shows: [[Show]] = []

    /// Reads the stored guide again (after the Apple TV wrote its own).
    func reloadFromDisk() { read() }

    nonisolated static var fileURL: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("guide.json.gz") }

    private var file: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("guide.json.gz") }

    init() { read() }

    func shows(for id: Int64) -> [Show] { map[id].flatMap { shows.indices.contains($0) ? shows[$0] : nil } ?? [] }
    func has(_ id: Int64) -> Bool { map[id] != nil }

    /// AP-2.7 – the whole guide: running now first, then by start; one channel per guide entry.
    func search(_ query: String, prefer: Set<Int64>) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else { return [] }
        let now = Date()
        var streamOf: [Int: Int64] = [:]
        for (sid, gi) in map {
            if let old = streamOf[gi], !(prefer.contains(sid) && !prefer.contains(old)) { continue }
            streamOf[gi] = sid
        }
        var hits: [Hit] = []
        for (gi, list) in shows.enumerated() {
            guard let sid = streamOf[gi] else { continue }
            for s in list where s.stop > now && s.title.localizedCaseInsensitiveContains(q) { hits.append(Hit(channelId: sid, show: s)) }
        }
        return Array(hits.sorted { a, b in
            let ra = a.show.start <= now, rb = b.show.start <= now
            return ra != rb ? ra : a.show.start < b.show.start
        }.prefix(40))
    }

    /// AP-3.5 – shows whose title holds one of the words, running now or starting until `until`;
    /// one per title + start, favourites win.
    func matching(_ terms: [String], prefer: Set<Int64>, until: Date = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: Date()) ?? Date(), limit: Int = 30) -> [Hit] {
        let words = terms.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        let now = Date()
        var best: [String: Hit] = [:]
        for (sid, gi) in map where shows.indices.contains(gi) {
            for s in shows[gi] where s.stop > now && s.start <= until && words.contains(where: { s.title.localizedCaseInsensitiveContains($0) }) {
                let k = "\(s.title)@\(s.start.timeIntervalSince1970)"
                if let old = best[k], !(prefer.contains(sid) && !prefer.contains(old.channelId)) { continue }
                best[k] = Hit(channelId: sid, show: s)
            }
        }
        return Array(best.values.sorted { $0.show.start < $1.show.start }.prefix(limit))
    }

    /// From the first TV in the Wi-Fi; at most every 3 hours unless forced.
    func refresh(from tv: TvDevice?, force: Bool = false) async {
        guard let tv, !loading else { return }
        if !force, let at = loadedAt, Date().timeIntervalSince(at) < 3 * 3600 { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let data = try await tv.get("/guide", timeout: 60)
            guard Gzip.decompress(data) != nil else { throw URLError(.cannotDecodeContentData) }
            try data.write(to: file, options: .atomic)
            read()
        } catch {
            self.error = "Programm vom Fernseher nicht geladen"
        }
    }

    private func read() {
        guard let gz = try? Data(contentsOf: file), let raw = Gzip.decompress(gz),
              let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let m = o["map"] as? [String: Int], let ch = o["ch"] as? [[[Any]]] else { return }
        map = Dictionary(uniqueKeysWithValues: m.compactMap { k, v in Int64(k).map { ($0, v) } })
        shows = ch.map { list in
            list.compactMap { s in
                guard s.count >= 3, let a = (s[0] as? NSNumber)?.doubleValue, let b = (s[1] as? NSNumber)?.doubleValue, let t = s[2] as? String else { return nil }
                return Show(start: Date(timeIntervalSince1970: a / 1000), stop: Date(timeIntervalSince1970: b / 1000), title: t)
            }
        }
        let at = ((o["report"] as? [String: Any])?["at"] as? NSNumber)?.doubleValue
        loadedAt = at.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
    }
}
