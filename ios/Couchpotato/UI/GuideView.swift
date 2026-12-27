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

struct GuideView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = GuideStore.shared
    @State private var filter = "fav"
    @State private var tick = 0

    private let hourWidth: CGFloat = 220
    private let rowHeight: CGFloat = 54
    private let nameWidth: CGFloat = 120

    private var channels: [LiveChannel] {
        let favs = model.favorites.filter { store.has($0.id) }
        switch filter {
        case let f where f.hasPrefix(AppModel.listPrefix):
            return model.channelList(String(f.dropFirst(AppModel.listPrefix.count)))?.channels.filter { store.has($0.id) } ?? []
        case "all":
            let ids = Set(favs.map(\.id))
            return favs + model.catalog.entries.filter { $0.kind == Entry.live && store.has($0.itemId) && !ids.contains($0.itemId) }
                .map { LiveChannel(id: $0.itemId, name: $0.name, logo: $0.image, cat: $0.cat) }
        default:
            return favs
        }
    }

    var body: some View {
        let start = floorHalfHour(Date().addingTimeInterval(-3600))
        let hours: Double = 30
        VStack(spacing: 0) {
            Picker("", selection: $filter) {
                Text("Favoriten").tag("fav")
                ForEach(model.channelLists, id: \.name) { l in Text(l.name).tag(AppModel.listPrefix + l.name) }
                Text("Alle").tag("all")
            }
            .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
            if channels.isEmpty {
                ContentUnavailableView(
                    store.loadedAt == nil ? "Noch kein Programm" : "Kein Programm",
                    systemImage: "calendar",
                    description: Text(store.loadedAt == nil
                        ? "Das Programm kommt vom Fernseher – im selben WLAN, Couchpotato auf dem Fire TV mit geladenem Programm."
                        : "Keiner deiner Favoriten hat Programm. „Alle mit Programm“ zeigt die Sender, die eins haben."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 4) {
                            ruler(start: start, hours: hours)
                            ForEach(channels) { c in row(c, start: start, hours: hours) }
                        }
                        .padding(.trailing, 20)
                    }
                    .onAppear { proxy.scrollTo("now", anchor: .leading) }
                }
            }
        }
        .navigationTitle("TV-Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await store.refresh(from: model.orderedTVs.first, force: true) } } label: {
                    if store.loading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(model.orderedTVs.isEmpty)
            }
        }
        .task { await store.refresh(from: model.orderedTVs.first) }
    }

    private func x(_ d: Date, _ start: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / 3600) * hourWidth }

    private func ruler(start: Date, hours: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: nameWidth + CGFloat(hours) * hourWidth, height: 22)
            ForEach(0..<Int(hours * 2), id: \.self) { k in
                let t = start.addingTimeInterval(Double(k) * 1800)
                Text(t.formatted(date: k == 0 || Calendar.current.component(.hour, from: t) == 0 && Calendar.current.component(.minute, from: t) == 0 ? .abbreviated : .omitted, time: .shortened))
                    .font(.caption2).foregroundStyle(Theme.muted)
                    .offset(x: nameWidth + x(t, start))
            }
            Color.clear.frame(width: 1, height: 1).offset(x: max(0, x(Date(), start) - 40)).id("now")
        }
    }

    private func row(_ c: LiveChannel, start: Date, hours: Double) -> some View {
        let end = start.addingTimeInterval(hours * 3600)
        let now = Date()
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: nameWidth + CGFloat(hours) * hourWidth, height: rowHeight)
            ForEach(store.shows(for: c.id).filter { $0.stop > start && $0.start < end }, id: \.self) { s in
                let a = max(s.start, start), b = min(s.stop, end)
                let running = s.start <= now && s.stop > now
                let reminded = tick >= 0 && model.hasReminder(c.id, s.start)
                Button {
                    if running { model.startLive([c], at: c, category: "TV-Guide", fullscreen: true) }
                    else if s.start > now { model.toggleReminder(c, s.start, s.stop, s.title); tick += 1 }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((reminded ? "⏰ " : "") + s.title).font(.footnote.weight(running ? .semibold : .regular)).lineLimit(1)
                        Text("\(s.start.formatted(date: .omitted, time: .shortened))–\(s.stop.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: max(x(b, start) - x(a, start) - 3, 4), height: rowHeight, alignment: .leading)
                    .background(running ? Theme.surface : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .offset(x: nameWidth + x(a, start))
            }
            if now > start && now < end {
                Rectangle().fill(Theme.accent).frame(width: 2, height: rowHeight).offset(x: nameWidth + x(now, start))
            }
            Text(c.name).font(.caption.weight(.semibold)).lineLimit(2)
                .frame(width: nameWidth - 8, height: rowHeight, alignment: .leading)
                .background(Theme.background)
        }
    }

    private func floorHalfHour(_ d: Date) -> Date {
        Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }
}
