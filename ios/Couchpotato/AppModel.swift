import Combine
import CryptoKit
import Foundation
import SwiftUI
#if os(iOS)
import WidgetKit
#endif

struct Profile: Identifiable, Hashable {
    var id: String
    var name: String
    var color: Int
    var kid: Bool
    var dailyMinutes: Int   // kids: screen time per day, 0 = no limit
    var bedtime: Int        // kids: minute of the day from which the profile is locked, -1 = none
    var animal: Int = -1    // avatar animal, -1 = picked from the id (like on the TVs)
    var maxFsk: Int = 6
    /// Data suffix like on the TVs: "" for the first profile, "_<id>" for the others.
    var suffix: String { id == "main" ? "" : "_\(id)" }

    static let animals = 12
    /// Same as on the TVs: Math.floorMod(id.hashCode(), 12) for profiles without a chosen animal.
    var animalIndex: Int {
        if animal >= 0 { return animal % Self.animals }
        var h: Int32 = 0
        for u in id.utf16 { h = h &* 31 &+ Int32(u) }
        return Int(((Int(h) % Self.animals) + Self.animals) % Self.animals)
    }
}

/// Something to play – the same unit the TVs store for "Weiterschauen".
struct PlayItem: Hashable {
    let key: String          // "vod:<id>", "ep:<id>", "live:<id>"
    let kind: String         // movie, episode, live
    let streamId: Int64
    let ext: String
    let title: String
    let subtitle: String?
    let image: String?
    let seriesId: Int64?

    init(key: String, kind: String, streamId: Int64, ext: String, title: String, subtitle: String?, image: String?, seriesId: Int64?) {
        self.key = key; self.kind = kind; self.streamId = streamId; self.ext = ext
        self.title = title; self.subtitle = subtitle; self.image = image; self.seriesId = seriesId
    }

    init?(json o: [String: Any]) {
        guard let key = o["key"] as? String, let kind = o["kind"] as? String,
              let id = (o["streamId"] as? NSNumber)?.int64Value ?? (o["streamId"] as? String).flatMap({ Int64($0) }) else { return nil }
        self.init(
            key: key, kind: kind, streamId: id, ext: (o["ext"] as? String) ?? "mp4",
            title: Names.display((o["title"] as? String) ?? ""), subtitle: o["subtitle"] as? String,
            image: o["image"] as? String,
            seriesId: (o["seriesId"] as? NSNumber)?.int64Value ?? (o["seriesId"] as? String).flatMap { Int64($0) }
        )
    }

    var json: [String: Any] {
        ["key": key, "kind": kind, "streamId": streamId, "ext": ext, "title": title,
         "subtitle": subtitle ?? NSNull(), "image": image ?? NSNull(), "seriesId": seriesId.map { NSNumber(value: $0) } ?? NSNull()]
    }

    static func live(_ c: LiveChannel) -> PlayItem {
        PlayItem(key: "live:\(c.id)", kind: "live", streamId: c.id, ext: "m3u8", title: c.name, subtitle: nil, image: c.logo, seriesId: nil)
    }

    static func movie(_ e: Entry) -> PlayItem {
        PlayItem(key: "vod:\(e.itemId)", kind: "movie", streamId: e.itemId, ext: e.ext, title: e.name, subtitle: nil, image: e.image, seriesId: nil)
    }
}

struct ProgressEntry: Identifiable, Hashable {
    let item: PlayItem
    let position: Double   // seconds
    let duration: Double
    let updatedAt: Date
    let upNext: Bool
    var id: String { item.key }
    var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
}

/// Something a TV was playing that can be continued on the iPhone.
struct HandoffOffer {
    let item: PlayItem
    let position: Double     // seconds
    let duration: Double
    let from: String         // the TV's name
    let at: Date
    let tv: TvDevice?        // set: the TV is playing right now (same Wi-Fi)
    let tvPlaying: Bool
}

/// The household file a TV writes when playback stops there (data/Handoff.kt on the TV).
enum Handoff {
    static let file = "handoff"
    static let key = "last"
}

struct PinRequest: Identifiable {
    let id = UUID()
    let title: String
    let setNew: Bool
    let onSuccess: () -> Void
}

/// App state: household data (profiles, favourites, progress, Meine Liste), IPTV login, catalogue, TVs nearby.
@MainActor
final class AppModel: ObservableObject {
    let data: HouseholdData
    let household: HouseholdSync
    let tvBrowser = TvBrowser()
    let screenTime = ScreenTime()

    @Published var login: XtreamLogin?
    @Published var demo: Bool { didSet { UserDefaults.standard.set(demo, forKey: "cp.demo") } }
    @Published private(set) var catalog: Catalog = .empty {
        didSet { index = CatalogIndex(catalog); memo = [:] }
    }
    /// Lookups over the catalogue, built once per catalogue (tens of thousands of titles).
    private(set) var index = CatalogIndex(.empty)
    /// Results derived from household data and catalogue, thrown away whenever either changes.
    private var memo: [String: Any] = [:]

    private func memoized<T>(_ key: String, _ make: () -> T) -> T {
        if let v = memo[key] as? T { return v }
        let v = make()
        memo[key] = v
        return v
    }
    @Published private(set) var profileId: String { didSet { UserDefaults.standard.set(profileId, forKey: "cp.profile"); memo = [:] } }
    @Published private(set) var vod: VodSession?
    @Published private(set) var live: LiveSession?
    @Published var liveFullscreen = false
    @Published var showProfiles = false
    @Published var showSearch = false
    @Published var openSettings = false
    @Published var showRemote = false
    @Published var notice: String?
    /// "Weiterschauen vom Fernseher" – shown as a card above the tab bar.
    @Published var handoff: HandoffOffer?
    @Published private(set) var loadingCatalog = false
    @Published var pendingIptv: XtreamLogin?
    @Published var pinRequest: PinRequest?
    @Published var lockedReason: String?           // kids: screen time is up
    @Published var preferredTV: String? { didSet { UserDefaults.standard.set(preferredTV, forKey: "cp.tv") } }

    let directory: URL
    let catalogStore: CatalogStore
    let titles: TitleInfoStore
    let epgStore = EpgStore()
    private var screenTicker: Timer?
    private var syncTask: Task<Void, Never>?
    private var forward: [AnyCancellable] = []

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Couchpotato", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directory = dir
        let data = HouseholdData(directory: dir)
        self.data = data
        household = HouseholdSync(data: data, directory: dir)
        catalogStore = CatalogStore(directory: dir)
        titles = TitleInfoStore(directory: dir)
        login = XtreamLogin.load()
        demo = UserDefaults.standard.bool(forKey: "cp.demo")
        profileId = UserDefaults.standard.string(forKey: "cp.profile") ?? "main"
        preferredTV = UserDefaults.standard.string(forKey: "cp.tv")
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("live.json"))   // catalogue of the first test build
        forward = [
            data.objectWillChange.sink { [weak self] _ in self?.householdChanged() },
            household.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            tvBrowser.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            // a TV turned up in the Wi-Fi: maybe it has a newer catalogue – costs the provider nothing
            tvBrowser.$devices.map { $0.map(\.name) }.removeDuplicates().dropFirst().sink { [weak self] names in
                guard !names.isEmpty else { return }
                Task { await self?.refreshCatalog(force: false, background: true) }
            },
        ]
        Task {
            if let c = await catalogStore.load() { catalog = withChannelNames(c) }
        }
        // kids: playing time counts against the day's screen time
        screenTicker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.countScreenTime() }
        }
    }

    private func countScreenTime() {
        guard profile.kid, (live?.engine.playing ?? false) || (vod?.engine.playing ?? false) else { return }
        screenTime.add(30, for: profile)
        if !mayPlay() {
            stopLive()
            closeVod()
        }
    }

    var ready: Bool { login != nil || household.linked || demo }
    var client: XtreamClient? { login.map { XtreamClient(login: $0) } }
    var demoOnly: Bool { demo && login == nil && catalog.entries.isEmpty }

    // MARK: profiles & kids

    var profiles: [Profile] {
        let list = (data.json("profiles", "list") as? [[String: Any]] ?? []).compactMap { o -> Profile? in
            guard let id = o["id"] as? String, let name = o["name"] as? String else { return nil }
            return Profile(id: id, name: name, color: (o["color"] as? Int) ?? 0, kid: (o["kid"] as? Bool) ?? false,
                           dailyMinutes: (o["limit"] as? Int) ?? 0, bedtime: (o["bed"] as? Int) ?? -1,
                           animal: (o["animal"] as? Int) ?? -1, maxFsk: (o["maxFsk"] as? Int) ?? 6)
        }
        return list.isEmpty ? [Profile(id: "main", name: "Ich", color: 0, kid: false, dailyMinutes: 0, bedtime: -1)] : list
    }

    /// Adds or changes a profile – same format as the TVs, so they show it too.
    func saveProfile(_ p: Profile) {
        var raw = data.json("profiles", "list") as? [[String: Any]] ?? []
        if raw.isEmpty { raw = [["id": "main", "name": "Ich", "color": 0, "kid": false]] }
        var o = raw.first { ($0["id"] as? String) == p.id } ?? [:]
        o["id"] = p.id; o["name"] = p.name; o["color"] = p.color; o["kid"] = p.kid
        o["maxFsk"] = p.maxFsk; o["animal"] = p.animal; o["limit"] = p.dailyMinutes; o["bed"] = p.bedtime
        if let i = raw.firstIndex(where: { ($0["id"] as? String) == p.id }) { raw[i] = o } else { raw.append(o) }
        data.setJSON("profiles", "list", raw)
        syncSoon()
    }

    func deleteProfile(_ id: String) {
        guard id != "main" else { return }
        let raw = (data.json("profiles", "list") as? [[String: Any]] ?? []).filter { ($0["id"] as? String) != id }
        data.setJSON("profiles", "list", raw)
        if profileId == id { profileId = "main" }
        syncSoon()
    }

    func newProfile() -> Profile {
        let used = Set(profiles.map(\.animalIndex))
        return Profile(id: String(UUID().uuidString.prefix(8)).lowercased(), name: "", color: profiles.count % 8, kid: false,
                       dailyMinutes: 0, bedtime: -1, animal: (0..<Profile.animals).first { !used.contains($0) } ?? 0)
    }

    // MARK: clearing history (current profile)

    func clearLiveHistory() {
        data.remove("couchpotato", "liveRecent" + profile.suffix)
        syncSoon()
    }

    /// prefix "vod:" for films, "ep:" for series.
    func clearProgress(prefix: String) {
        let file = "progress" + profile.suffix
        for key in data.keys(file) where key.hasPrefix(prefix) { data.remove(file, key) }
        syncSoon()
    }

    /// What "Für dich" learned from (history and watched episodes).
    func clearWatchHistory() {
        for file in ["history" + profile.suffix, "watched" + profile.suffix] {
            for key in data.keys(file) { data.remove(file, key) }
        }
        syncSoon()
    }

    func clearMyList() {
        let file = "watchlist" + profile.suffix
        for key in data.keys(file) { data.remove(file, key) }
        syncSoon()
    }

    // MARK: categories (hidden, order, kids) – shared with the TVs

    func isHidden(_ kind: Character, _ c: LiveCategory) -> Bool { data.stringSet("couchpotato", "hiddenCats").contains("\(kind):\(c.id)") }

    func setHidden(_ kind: Character, _ c: LiveCategory, _ hidden: Bool) {
        var set = data.stringSet("couchpotato", "hiddenCats")
        if hidden { set.insert("\(kind):\(c.id)") } else { set.remove("\(kind):\(c.id)") }
        data.setStringSet("couchpotato", "hiddenCats", set)
        syncSoon()
    }

    /// All categories of a kind in the user's order (hidden ones included).
    func orderedCategories(_ kind: Character) -> [LiveCategory] {
        let all = catalog.categories[kind] ?? []
        let order = data.json("couchpotato", "catOrder_\(kind)") as? [String] ?? []
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return all.enumerated().sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }.map(\.element)
    }

    func saveOrder(_ kind: Character, _ list: [LiveCategory]) {
        data.setJSON("couchpotato", "catOrder_\(kind)", list.map(\.id))
        syncSoon()
    }

    func resetOrder(_ kind: Character) {
        data.remove("couchpotato", "catOrder_\(kind)")
        syncSoon()
    }

    /// "Alle ausblenden" / "Alle einblenden" in one go (one sync instead of hundreds).
    func setHidden(_ kind: Character, _ cats: [LiveCategory], _ hidden: Bool) {
        var set = data.stringSet("couchpotato", "hiddenCats")
        for c in cats { if hidden { set.insert("\(kind):\(c.id)") } else { set.remove("\(kind):\(c.id)") } }
        data.setStringSet("couchpotato", "hiddenCats", set)
        syncSoon()
    }

    func setKidCategories(_ kind: Character, _ cats: [LiveCategory], _ on: Bool) {
        var set = data.stringSet("profiles", "kidCats")
        for c in cats { if on { set.insert("\(kind):\(c.id)") } else { set.remove("\(kind):\(c.id)") } }
        data.setStringSet("profiles", "kidCats", set)
        syncSoon()
    }

    func isKidCategory(_ kind: Character, _ c: LiveCategory) -> Bool { data.stringSet("profiles", "kidCats").contains("\(kind):\(c.id)") }

    func setKidCategory(_ kind: Character, _ c: LiveCategory, _ on: Bool) {
        var set = data.stringSet("profiles", "kidCats")
        if on { set.insert("\(kind):\(c.id)") } else { set.remove("\(kind):\(c.id)") }
        data.setStringSet("profiles", "kidCats", set)
        syncSoon()
    }

    var profile: Profile { profiles.first { $0.id == profileId } ?? profiles[0] }

    /// Leaving a kids profile needs the parents' PIN (like on the TVs); entering one first sets a PIN if there is none.
    func chooseProfile(_ id: String) {
        guard id != profile.id, let target = profiles.first(where: { $0.id == id }) else { return }
        if profile.kid {
            pinRequest = PinRequest(title: "Eltern-PIN, um das Kinderprofil zu verlassen", setNew: !ParentPin.isSet) { [weak self] in self?.profileId = id }
        } else if target.kid && !ParentPin.isSet {
            pinRequest = PinRequest(title: "Lege zuerst eine Eltern-PIN fest – damit verlässt man das Kinderprofil wieder", setNew: true) { [weak self] in self?.profileId = id }
        } else {
            profileId = id
        }
    }

    /// Categories a kids profile may see ("m:<id>", "s:<id>", "l:<id>"); nil = everything.
    private var kidAllowed: Set<String>? {
        memoized("kidAllowed") { profile.kid ? data.stringSet("profiles", "kidCats") : nil }
    }

    private var hiddenSet: Set<String> { memoized("hidden") { data.stringSet("couchpotato", "hiddenCats") } }

    func allowed(_ e: Entry) -> Bool {
        let key = e.categoryKey
        if hiddenSet.contains(key) { return false }
        if let kid = kidAllowed { return kid.contains(key) }
        return true
    }

    // MARK: categories & titles

    #if DEBUG
    /// Screenshots in the simulator only: sample titles instead of a provider (see TVScreenshots).
    func installSampleCatalog(_ c: Catalog) { catalog = c; memo = [:]; demo = true }
    #endif

    func categories(_ kind: Character) -> [LiveCategory] {
        if kind == Entry.live && demoOnly { return DemoSource.categories }
        return memoized("cats\(kind)") {
            let hidden = hiddenSet
            let kid = kidAllowed
            let order = data.json("couchpotato", "catOrder_\(kind)") as? [String] ?? []
            let used = index.byCategory[kind] ?? [:]
            let visible = (catalog.categories[kind] ?? []).filter { c in
                let key = "\(kind):\(c.id)"
                return !hidden.contains(key) && (kid?.contains(key) ?? true) && used[c.id] != nil
            }
            guard !order.isEmpty else { return visible }
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            return visible.enumerated().sorted { a, b in
                (rank[a.element.id] ?? Int.max, a.offset) < (rank[b.element.id] ?? Int.max, b.offset)
            }.map(\.element)
        }
    }

    func titles(_ kind: Character, in category: LiveCategory) -> [Entry] {
        index.byCategory[kind]?[category.id] ?? []
    }

    func newest(_ kind: Character, limit: Int = 30) -> [Entry] {
        memoized("new\(kind)\(limit)") {
            var out: [Entry] = []
            for e in index.newest[kind] ?? [] where allowed(e) {
                out.append(e)
                if out.count == limit { break }
            }
            return out
        }
    }

    func entry(_ kind: Character, _ id: Int64) -> Entry? { index.byId["\(kind):\(id)"] }

    /// The same filter as [allowed], but usable off the main thread (for search).
    func searchFilter() -> @Sendable (Entry) -> Bool {
        let hidden = hiddenSet, kid = kidAllowed
        return { e in
            let key = e.categoryKey
            if hidden.contains(key) { return false }
            if let kid { return kid.contains(key) }
            return true
        }
    }

    // MARK: live TV

    func channels(in category: LiveCategory) -> [LiveChannel] {
        if demoOnly { return DemoSource.channels }
        return memoized("ch\(category.id)") { titles(Entry.live, in: category).map(\.channel) }
    }

    var allChannels: [LiveChannel] {
        if demoOnly { return DemoSource.channels }
        return memoized("allch") { (index.newest[Entry.live] ?? []).filter(allowed).map(\.channel) }
    }

    var favorites: [LiveChannel] { memoized("favs") { channelList("liveFavs") } }
    var recent: [LiveChannel] { memoized("recent") { channelList("liveRecent") } }

    func isFavorite(_ c: LiveChannel) -> Bool { memoized("favIds") { Set(favorites.map(\.id)) }.contains(c.id) }

    func toggleFavorite(_ c: LiveChannel) {
        var list = favorites
        if let i = list.firstIndex(where: { $0.id == c.id }) { list.remove(at: i) } else { list.append(c) }
        saveChannels("liveFavs", list)
        syncSoon()
    }

    func moveFavorites(from: IndexSet, to: Int) {
        var list = favorites
        list.move(fromOffsets: from, toOffset: to)
        saveChannels("liveFavs", list)
        syncSoon()
    }

    private func channelList(_ key: String) -> [LiveChannel] {
        let arr = data.json("couchpotato", key + profile.suffix) as? [[String: Any]] ?? []
        var seen = Set<Int64>()
        let kid = kidAllowed
        return arr.compactMap { o in
            guard let id = (o["id"] as? NSNumber)?.int64Value, seen.insert(id).inserted else { return nil }
            let c = LiveChannel(id: id, name: channelNames[id] ?? Names.display(o["name"] as? String ?? ""), logo: o["logo"] as? String, cat: o["cat"] as? String)
            if let kid, !kid.contains("l:\(c.cat ?? "")") { return nil }
            return c
        }
    }

    private func saveChannels(_ key: String, _ list: [LiveChannel]) {
        let arr: [[String: Any]] = list.map { c in
            var o: [String: Any] = ["id": c.id, "name": c.name]
            if let l = c.logo { o["logo"] = l }
            if let cat = c.cat { o["cat"] = cat }
            return o
        }
        data.setJSON("couchpotato", key + profile.suffix, arr)
    }

    // MARK: Meine Liste (same keys as on the TVs: "m:<id>" / "s:<id>" → added at)

    private var watchlistFile: String { "watchlist" + profile.suffix }

    func onList(_ e: Entry) -> Bool { data.value(watchlistFile, e.id) != nil }

    func toggleList(_ e: Entry) {
        if onList(e) { data.remove(watchlistFile, e.id) } else { data.setLong(watchlistFile, e.id, Int64(Date().timeIntervalSince1970 * 1000)) }
        syncSoon()
    }

    var myList: [Entry] {
        memoized("mylist") {
            let keys = data.keys(watchlistFile)
            let added = Dictionary(keys.map { ($0, (data.value(watchlistFile, $0) as? NSNumber)?.int64Value ?? 0) }, uniquingKeysWith: { a, _ in a })
            return keys.compactMap { index.byId[$0] }.filter(allowed).sorted { (added[$0.id] ?? 0) > (added[$1.id] ?? 0) }
        }
    }

    // MARK: catalogue

    func refreshCatalog(force: Bool, background: Bool) async {
        guard !loadingCatalog else { return }
        loadingCatalog = true
        defer { loadingCatalog = false }
        // 1. a TV of the household with a newer catalogue: no request to the provider at all
        for tv in orderedTVs {
            guard let info = try? await tv.getJSON("/info"), let stamp = (info["catalog"] as? NSNumber)?.doubleValue, stamp > 0 else { continue }
            let tvDate = Date(timeIntervalSince1970: stamp)
            if !catalog.entries.isEmpty && tvDate.timeIntervalSince(catalog.fetchedAt) < 60 {
                if !force || Date().timeIntervalSince(tvDate) < 24 * 3600 { return }   // ours is as new as the TV's
                break
            }
            do {
                async let tsv = tv.get("/catalog", timeout: 120)
                async let cats = tv.get("/categories")
                catalog = withChannelNames(try await catalogStore.store(tsvData: tsv, categories: cats, modified: tvDate, source: "Fernseher „\(tv.name)“"))
                return
            } catch {
                continue
            }
        }
        // 2. the provider: 6 requests, at most once a day unless asked
        guard let login else {
            if force && !background { notice = "Kein Fernseher im WLAN gefunden und kein eigener IPTV-Zugang eingetragen." }
            return
        }
        if !force, !catalog.entries.isEmpty, Date().timeIntervalSince(catalog.fetchedAt) < Double(Prefs.catalogHours) * 3600 { return }
        do {
            catalog = withChannelNames(try await catalogStore.download(XtreamClient(login: login, background: background)))
        } catch {
            if !background { notice = error.localizedDescription }
        }
    }

    // MARK: playing

    func mayPlay() -> Bool {
        guard profile.kid else { return true }
        switch screenTime.state(profile) {
        case .allowed: return true
        case .limit(let evening): lockedReason = evening ? "Gute Nacht – für heute ist die Fernsehzeit vorbei" : "Die Fernsehzeit für heute ist aufgebraucht"
        case .bedtime(let at): lockedReason = "Ab \(at) Uhr ist Schlafenszeit"
        }
        return false
    }

    private var needLogin: String {
        tvBrowser.devices.isEmpty
            ? "Zum Abspielen auf dem iPhone braucht es den IPTV-Zugang (Einstellungen)."
            : "Zum Abspielen auf dem iPhone braucht es den IPTV-Zugang (Einstellungen) – oder spiel es auf dem Fernseher ab."
    }

    // live TV

    /// Starts a channel – in the preview of the live list, or straight in full screen.
    func startLive(_ list: [LiveChannel], at channel: LiveChannel, category: String, fullscreen: Bool) {
        guard mayPlay() else { return }
        if fullscreen { handoff = nil }
        guard channel.id < 0 || client != nil else { notice = needLogin; return }
        closeVod()
        if let live, live.channels.map(\.id) == list.map(\.id), let i = list.firstIndex(where: { $0.id == channel.id }) {
            if live.current.id != channel.id { live.tune(i) }
        } else {
            live?.stop()
            live = LiveSession(model: self, channels: list, index: list.firstIndex { $0.id == channel.id } ?? 0, category: category)
        }
        if fullscreen { liveFullscreen = true }
    }

    func play(_ channel: LiveChannel, in list: [LiveChannel], category: String = "Live-TV") {
        startLive(list, at: channel, category: category, fullscreen: true)
    }

    func stopLive() {
        liveFullscreen = false
        live?.stop()
        live = nil
    }

    /// Remembers a channel as watched last (the TVs show those behind the favourites).
    func rememberWatched(_ channel: LiveChannel) {
        guard channel.id > 0 else { return }
        var recents = recent.filter { $0.id != channel.id }
        recents.insert(channel, at: 0)
        saveChannels("liveRecent", Array(recents.prefix(10)))
        syncSoon()
    }

    // films & episodes

    func streamURL(_ item: PlayItem) -> URL? {
        guard let client else { return nil }
        return item.kind == "episode" ? client.episodeURL(item.streamId, ext: item.ext) : client.movieURL(item.streamId, ext: item.ext)
    }

    func play(_ item: PlayItem, from start: Double = 0, queue: [PlayItem] = []) {
        guard mayPlay() else { return }
        handoff = nil
        guard client != nil else { notice = needLogin; return }
        stopLive()
        vod?.stop()
        vod = VodSession(model: self, item: item, start: start, queue: queue)
    }

    func closeVod() {
        vod?.stop()
        vod = nil
        if quietChanges { quietChanges = false; objectWillChange.send() }
    }

    private var quietChanges = false

    /// Only what depends on the changed file is recomputed. Progress during playback (every 10 s)
    /// doesn't redraw the whole app behind the player – the rows update when it closes.
    private func householdChanged() {
        if data.lastChanged == nil || data.lastChanged == Handoff.file { Task { await checkHandoff() } }
        guard let file = data.lastChanged else { memo = [:]; objectWillChange.send(); return }
        let s = profile.suffix
        switch file {
        case "progress" + s, "history" + s, "watched" + s:
            memo["continue"] = nil; memo["foryou"] = nil
            if vod != nil { quietChanges = true; return }
        case "watchlist" + s:
            memo["mylist"] = nil; memo["foryou"] = nil
        case _ where file.hasPrefix("progress") || file.hasPrefix("history") || file.hasPrefix("watched") || file.hasPrefix("watchlist"):
            return                                       // another profile's data – nothing on screen changes
        case "couchpotato":
            if data.string("couchpotato", "channelNames") != namesRaw { catalog = withChannelNames(catalog) } else { memo = [:] }
        default:
            memo = [:]
        }
        objectWillChange.send()
    }

    // MARK: own channel names (AP-1.8) – in the household, so every device shows them

    private var namesRaw: String?
    private var namesCache: [Int64: String] = [:]

    var channelNames: [Int64: String] {
        let raw = data.string("couchpotato", "channelNames")
        if raw != namesRaw {
            namesRaw = raw
            let o = (raw?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
            namesCache = Dictionary(uniqueKeysWithValues: o.compactMap { k, v in Int64(k).map { ($0, v) } })
        }
        return namesCache
    }

    private func withChannelNames(_ c: Catalog) -> Catalog {
        let names = channelNames
        var c = c
        guard !names.isEmpty || c.entries.contains(where: { $0.provName != nil }) else { return c }
        c.entries = c.entries.map { e in
            guard e.kind == Entry.live else { return e }
            var e = e
            if e.provName == nil, names[e.itemId] != nil { e.provName = e.name; e.provNorm = e.norm }
            if let own = names[e.itemId] {
                e.name = own
                e.norm = (e.provNorm ?? e.norm) + " " + Catalog.normalize(own)
            } else if let p = e.provName {
                e.name = p; e.norm = e.provNorm ?? e.norm; e.provName = nil; e.provNorm = nil
            }
            return e
        }
        return c
    }

    // MARK: own channel lists (AP-2.3) – same household entry as the TVs

    static let listPrefix = "list:"
    struct ChannelList { let name: String; let channels: [LiveChannel] }

    var channelLists: [ChannelList] {
        guard let raw = data.string("couchpotato", "channelLists" + profile.suffix)?.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]] else { return [] }
        return arr.map { o in
            ChannelList(name: o["name"] as? String ?? "", channels: (o["ch"] as? [[String: Any]] ?? []).compactMap { c in
                guard let id = (c["id"] as? NSNumber)?.int64Value else { return nil }
                return LiveChannel(id: id, name: channelNames[id] ?? (c["name"] as? String ?? ""), logo: (c["logo"] as? String).flatMap { $0.isEmpty ? nil : $0 }, cat: (c["cat"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            })
        }
    }

    func channelList(_ name: String) -> ChannelList? { channelLists.first { $0.name == name } }

    /// Adds or removes; a new name makes a new list.
    func toggleChannelList(_ name: String, _ c: LiveChannel) {
        var lists = channelLists
        if let i = lists.firstIndex(where: { $0.name == name }) {
            let l = lists[i]
            let inIt = l.channels.contains { $0.id == c.id }
            lists[i] = ChannelList(name: l.name, channels: inIt ? l.channels.filter { $0.id != c.id } : l.channels + [c])
            notice = inIt ? "Aus „\(name)“ entfernt" : "In „\(name)“"
        } else {
            lists.append(ChannelList(name: String(name.trimmingCharacters(in: .whitespaces).prefix(30)), channels: [c]))
            notice = "Liste „\(name)“ angelegt"
        }
        let arr: [[String: Any]] = lists.map { l in
            ["name": l.name, "ch": l.channels.map { ["id": $0.id, "name": $0.name, "logo": $0.logo ?? "", "cat": $0.cat ?? ""] }]
        }
        let json = (try? JSONSerialization.data(withJSONObject: arr)).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "channelLists" + profile.suffix, json)
        objectWillChange.send()
    }

    // MARK: reminders (AP-3.3) – same household list as the TVs; the TVs show the note and switch

    private var reminderList: [[String: Any]] {
        (data.string("couchpotato", "reminders")?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    struct Reminder: Hashable { let channel: LiveChannel; let start: Date; let stop: Date; let title: String }

    /// Reminders that haven't ended yet (the Apple TV shows the note and switches, like the Fire TV).
    var reminders: [Reminder] {
        let now = Date()
        return reminderList.compactMap { o in
            guard let id = (o["ch"] as? NSNumber)?.int64Value, let a = (o["start"] as? NSNumber)?.doubleValue,
                  let b = (o["stop"] as? NSNumber)?.doubleValue else { return nil }
            let stop = Date(timeIntervalSince1970: b / 1000)
            guard stop > now else { return nil }
            let c = allChannels.first { $0.id == id } ?? LiveChannel(id: id, name: o["name"] as? String ?? "", logo: (o["logo"] as? String).flatMap { $0.isEmpty ? nil : $0 }, cat: o["cat"] as? String)
            return Reminder(channel: c, start: Date(timeIntervalSince1970: a / 1000), stop: stop, title: o["title"] as? String ?? "")
        }
        .sorted { $0.start < $1.start }
    }

    func hasReminder(_ channelId: Int64, _ start: Date) -> Bool {
        let ms = Int64(start.timeIntervalSince1970 * 1000)
        return reminderList.contains { ($0["ch"] as? NSNumber)?.int64Value == channelId && ($0["start"] as? NSNumber)?.int64Value == ms }
    }

    func toggleReminder(_ c: LiveChannel, _ start: Date, _ stop: Date, _ title: String) {
        let ms = Int64(start.timeIntervalSince1970 * 1000)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var list = reminderList.filter { (($0["stop"] as? NSNumber)?.int64Value ?? 0) > now }
        if let i = list.firstIndex(where: { ($0["ch"] as? NSNumber)?.int64Value == c.id && ($0["start"] as? NSNumber)?.int64Value == ms }) {
            list.remove(at: i)
            notice = "Erinnerung gelöscht"
        } else {
            list.append(["ch": c.id, "name": c.name, "logo": c.logo ?? "", "cat": c.cat ?? "", "start": ms,
                         "stop": Int64(stop.timeIntervalSince1970 * 1000), "title": title])
            notice = "Erinnerung gesetzt – der Fernseher schaltet zum Start um"
        }
        let json = (try? JSONSerialization.data(withJSONObject: list)).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "reminders", json)
        objectWillChange.send()
    }

    // MARK: providers (AP-4.5) – groundwork for a second provider, same ids as the TVs

    /// First 8 hex digits of SHA-256(server|user), lowercased, without a trailing slash.
    static func providerId(_ l: XtreamLogin) -> String? {
        var base = l.base.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let user = l.user.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !base.isEmpty, !user.isEmpty else { return nil }
        let d = SHA256.hash(data: Data("\(base.lowercased())|\(user)".utf8))
        return d.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    func registerProvider(_ l: XtreamLogin) {
        guard let id = Self.providerId(l) else { return }
        var all = (data.string("couchpotato", "providers")?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if all[id] != nil && data.string("couchpotato", "providerActive") == id { return }
        if all[id] == nil { all[id] = ["host": URL(string: l.server)?.host ?? l.server, "at": Int64(Date().timeIntervalSince1970 * 1000)] }
        data.setString("couchpotato", "providers", (try? JSONSerialization.data(withJSONObject: all)).flatMap { String(data: $0, encoding: .utf8) })
        data.setString("couchpotato", "providerActive", id)
    }

    // MARK: intro (AP-4.2) – same household entry as the TVs ("intro": {seriesId: {from, to, n, ep}}, ms)

    struct IntroMark { let from: Double; let to: Double; let n: Int; let ep: String }   // seconds

    private var introAll: [String: [String: Any]] {
        (data.string("couchpotato", "intro")?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] } ?? [:]
    }

    func introMark(_ seriesId: Int64) -> IntroMark? {
        guard let m = introAll[String(seriesId)] else { return nil }
        func num(_ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
        return IntroMark(from: num("from") / 1000, to: num("to") / 1000, n: Int(num("n")), ep: m["ep"] as? String ?? "")
    }

    func learnedIntro(_ seriesId: Int64) -> IntroMark? { introMark(seriesId).flatMap { $0.n >= 2 && $0.to > $0.from ? $0 : nil } }

    /// A jump of 20 s – 4 min in the first 10 minutes; the same in two episodes = the intro.
    func observeIntro(_ seriesId: Int64, episode: String, from: Double, to: Double) {
        let jump = to - from
        guard from <= 600, jump >= 20, jump <= 240 else { return }
        let old = introMark(seriesId)
        var m: IntroMark
        if let old {
            if old.ep == episode { m = IntroMark(from: from, to: to, n: old.n, ep: episode) }
            else if abs(old.from - from) <= 20 && abs(old.to - to) <= 20 { m = IntroMark(from: (old.from + from) / 2, to: (old.to + to) / 2, n: old.n + 1, ep: episode) }
            else if old.n >= 3 { m = old }
            else { m = IntroMark(from: from, to: to, n: 1, ep: episode) }
        } else { m = IntroMark(from: from, to: to, n: 1, ep: episode) }
        var all = introAll
        all[String(seriesId)] = ["from": Int64(m.from * 1000), "to": Int64(m.to * 1000), "n": m.n, "ep": m.ep]
        let json = (try? JSONSerialization.data(withJSONObject: all)).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "intro", json)
    }

    // MARK: follow (AP-3.5) – words you follow, same household entry as the TVs ("follow" + profile)

    static let followDefaults = ["Bundesliga", "Champions League", "Europa League", "DFB-Pokal", "Länderspiel", "Formel 1", "Handball", "Darts", "Boxen", "NFL"]

    var follows: [String] {
        (data.string("couchpotato", "follow" + profile.suffix)?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] }?
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? []
    }

    func isFollowing(_ term: String) -> Bool { follows.contains { $0.caseInsensitiveCompare(term.trimmingCharacters(in: .whitespaces)) == .orderedSame } }

    func toggleFollow(_ term: String) {
        let t = String(term.trimmingCharacters(in: .whitespaces).prefix(40))
        guard !t.isEmpty else { return }
        let on = !isFollowing(t)
        let list = on ? follows + [t] : follows.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        let json = (try? JSONSerialization.data(withJSONObject: list)).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "follow" + profile.suffix, json)
        notice = on ? "Du folgst „\(t)“ – Erinnerungen kommen von selbst" : "Du folgst „\(t)“ nicht mehr"
        objectWillChange.send()
        if on { followReminders() }
    }

    /// What you follow gets reminders by itself (next 36 hours, at most 12 at a time); the TVs do the same.
    func followReminders() {
        let terms = follows
        guard !terms.isEmpty else { return }
        let now = Date(), nowMs = Int64(now.timeIntervalSince1970 * 1000)
        var list = reminderList.filter { (($0["stop"] as? NSNumber)?.int64Value ?? 0) > nowMs }
        let before = list.count
        for h in GuideStore.shared.matching(terms, prefer: Set(favorites.map(\.id)), until: now.addingTimeInterval(36 * 3600)) where h.show.start > now {
            if list.count >= 12 { break }
            let ms = Int64(h.show.start.timeIntervalSince1970 * 1000)
            if list.contains(where: { (($0["ch"] as? NSNumber)?.int64Value == h.channelId || $0["title"] as? String == h.show.title) && ($0["start"] as? NSNumber)?.int64Value == ms }) { continue }
            guard let c = allChannels.first(where: { $0.id == h.channelId }) else { continue }
            list.append(["ch": c.id, "name": c.name, "logo": c.logo ?? "", "cat": c.cat ?? "", "start": ms,
                         "stop": Int64(h.show.stop.timeIntervalSince1970 * 1000), "title": h.show.title])
        }
        guard list.count != before else { return }
        let json = (try? JSONSerialization.data(withJSONObject: list)).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "reminders", json)
        objectWillChange.send()
    }

    /// AP-1.9 – a backup file replaces the household data here (and on the TVs at the next sync).
    func restoreBackup(_ snapshot: [String: Any]) {
        data.replace(with: snapshot)
        catalog = withChannelNames(catalog)
        memo = [:]
        objectWillChange.send()
        if household.linked { Task { await syncNow(quiet: true) } }
    }

    /// Empty name = the provider's name again.
    func renameChannel(_ id: Int64, _ name: String) {
        var names = channelNames
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if clean.isEmpty { names[id] = nil } else { names[id] = clean }
        let json = (try? JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: names.map { (String($0.key), $0.value) }))).flatMap { String(data: $0, encoding: .utf8) }
        data.setString("couchpotato", "channelNames", json)
        catalog = withChannelNames(catalog)
    }

    func playMovie(_ e: Entry) {
        let item = PlayItem.movie(e)
        play(item, from: startPosition(item.key))
    }

    /// Where to start: the saved position, or from the beginning when it was finished (or is "up next").
    private func startPosition(_ key: String) -> Double {
        guard let p = progress(key), !p.upNext, !Self.isFinished(p.position, p.duration) else { return 0 }
        return p.position
    }

    func playEpisode(_ e: Episode, of s: SeriesInfo, from start: Double? = nil) {
        let item = s.item(e)
        let rest = s.episodes.drop { $0.id != e.id }.dropFirst().prefix(40).map { s.item($0) }
        play(item, from: start ?? startPosition(item.key), queue: Array(rest))
    }

    // MARK: widget (AP-4.7)

    private var widgetShared: [ContinueShareItem] = []

    /// Hands the first entries of "Weiterschauen" to the Home Screen widget (only when they changed).
    func updateWidget() {
        let items = continueWatching.prefix(4).map { e in
            ContinueShareItem(key: e.item.key, title: e.item.title, subtitle: e.item.subtitle, image: e.item.image,
                              fraction: (e.fraction * 20).rounded() / 20)
        }
        guard items != widgetShared else { return }
        widgetShared = items
        #if os(iOS)
        ContinueShare.write(items)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// couchpotato://continue/<key> from the widget.
    func open(_ url: URL) {
        guard url.scheme == "couchpotato", url.host == "continue" else { return }
        let key = url.path.dropFirst().removingPercentEncoding ?? String(url.path.dropFirst())
        if let e = continueWatching.first(where: { $0.item.key == key }) { resume(e) }
    }

    func resume(_ e: ProgressEntry) {
        if let sid = e.item.seriesId, let series = entry(Entry.series, sid) {
            Task {
                if let info = try? await titles.series(series, tv: orderedTVs.first, client: client),
                   let ep = info.episodes.first(where: { $0.id == e.item.streamId }) {
                    playEpisode(ep, of: info)
                } else {
                    play(e.item, from: e.upNext ? 0 : e.position)
                }
            }
        } else {
            play(e.item, from: e.upNext ? 0 : e.position)
        }
    }

    // MARK: Weiterschauen

    func progress(_ key: String) -> ProgressEntry? {
        let file = "progress" + profile.suffix
        guard let o = data.json(file, key) as? [String: Any], let itemJson = o["item"] as? [String: Any], let item = PlayItem(json: itemJson) else { return nil }
        return ProgressEntry(
            item: item,
            position: Double((o["pos"] as? NSNumber)?.int64Value ?? 0) / 1000,
            duration: Double((o["dur"] as? NSNumber)?.int64Value ?? 0) / 1000,
            updatedAt: Date(timeIntervalSince1970: Double((o["at"] as? NSNumber)?.int64Value ?? 0) / 1000),
            upNext: (o["upNext"] as? Bool) ?? false
        )
    }

    var continueWatching: [ProgressEntry] { memoized("continue") { computeContinue() } }

    private func computeContinue() -> [ProgressEntry] {
        let file = "progress" + profile.suffix
        let hidden = data.stringSet("couchpotato", "hiddenContinue" + profile.suffix)
        return data.keys(file).compactMap { key -> ProgressEntry? in
            guard !hidden.contains(key), let e = progress(key) else { return nil }
            guard e.upNext || (e.position > 10 && !Self.isFinished(e.position, e.duration)) else { return nil }
            if profile.kid, !kidMayWatch(e.item) { return nil }
            return e
        }
        .sorted { $0.updatedAt > $1.updatedAt }
        .prefix(30).map { $0 }
    }

    private func kidMayWatch(_ item: PlayItem) -> Bool {
        let e = item.kind == "episode" ? item.seriesId.flatMap { entry(Entry.series, $0) } : entry(Entry.movie, item.streamId)
        return e.map(allowed) ?? false
    }

    /// Watched to the end – the last 10 % (end credits) or the last 2 minutes. Same rule as on the TVs.
    nonisolated static func isFinished(_ position: Double, _ duration: Double) -> Bool {
        duration > 0 && (position >= duration * 0.9 || (duration >= 600 && duration - position <= 120))
    }

    /// Same rules as on the TVs: keep only the latest episode per series; finished = gone (next episode queued).
    func saveProgress(_ item: PlayItem, position: Double, duration: Double, next: PlayItem? = nil) {
        guard item.kind != "live", position > 0 else { return }
        let file = "progress" + profile.suffix
        let finished = Self.isFinished(position, duration)
        if let sid = item.seriesId {
            for key in data.keys(file) where key != item.key {
                if let o = data.json(file, key) as? [String: Any], let i = o["item"] as? [String: Any],
                   (i["seriesId"] as? NSNumber)?.int64Value == sid { data.remove(file, key) }
            }
        }
        addHistory(item, finished: finished)
        if finished {
            data.remove(file, item.key)
            if let next {
                data.setJSON(file, next.key, ["item": next.json, "pos": 0, "dur": 0, "at": Int64(Date().timeIntervalSince1970 * 1000), "upNext": true] as [String: Any])
            }
        } else {
            data.setJSON(file, item.key, [
                "item": item.json, "pos": Int64(position * 1000), "dur": Int64(max(duration, 0) * 1000),
                "at": Int64(Date().timeIntervalSince1970 * 1000), "upNext": false,
            ].merging(login.flatMap(Self.providerId).map { ["prov": $0] } ?? [:]) { a, _ in a } as [String: Any])
        }
        syncSoon()
    }

    // MARK: Für dich (same files as the TVs, so it syncs both ways)

    private var historyFile: String { "history" + profile.suffix }

    /// "m:<film>" / "s:<series>" → last watched (ms), max 400 – like WatchHistory on the TVs.
    private func addHistory(_ item: PlayItem, finished: Bool) {
        let key: String
        if item.kind == "movie" { key = "m:\(item.streamId)" } else if let sid = item.seriesId { key = "s:\(sid)" } else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        // progress is saved every 10 s – the day is what counts for "Für dich", so don't churn the sync
        let last = (data.value(historyFile, key) as? NSNumber)?.int64Value ?? 0
        if now - last > 3_600_000 {
            data.setLong(historyFile, key, now)
            let keys = data.keys(historyFile)
            if keys.count > 400 {
                let old = keys.map { ($0, (data.value(historyFile, $0) as? NSNumber)?.int64Value ?? 0) }.sorted { $0.1 < $1.1 }
                for (k, _) in old.prefix(keys.count - 400) { data.remove(historyFile, k) }
            }
        }
        if finished, item.kind == "episode", let sid = item.seriesId {
            let file = "watched" + profile.suffix, wkey = "s:\(sid)"
            let set = data.stringSet(file, wkey)
            if !set.contains(String(item.streamId)) { data.setStringSet(file, wkey, set.union([String(item.streamId)])) }
        }
    }

    private func longMap(_ file: String) -> [String: Int64] {
        Dictionary(data.keys(file).map { ($0, (data.value(file, $0) as? NSNumber)?.int64Value ?? 0) }, uniquingKeysWith: { a, _ in a })
    }

    private var recCache: (sig: Int, items: [Entry], personal: Bool)?

    /// "Für dich" – recomputed only when history, list, hidden categories, profile or catalogue change.
    var forYou: (items: [Entry], personal: Bool) {
        memoized("foryou") {
            let history = longMap(historyFile), list = longMap(watchlistFile)
            var h = Hasher()
            h.combine(profile.id); h.combine(catalog.entries.count); h.combine(catalog.fetchedAt)
            h.combine(hiddenSet); h.combine(kidAllowed); h.combine(history); h.combine(list)
            let sig = h.finalize()
            if let c = recCache, c.sig == sig { return (c.items, c.personal) }
            // the whole catalogue is scored in the background; until then the last result stays on screen
            if recRunning != sig {
                recRunning = sig
                let entries = catalog.entries, hidden = hiddenSet, kid = kidAllowed
                Task.detached(priority: .utility) { [weak self] in
                    let r = Recommender.recommend(entries, allowed: { e in
                        let key = e.categoryKey
                        if hidden.contains(key) { return false }
                        if let kid { return kid.contains(key) }
                        return true
                    }, history: history, watchlist: list)
                    await MainActor.run {
                        guard let self, self.recRunning == sig else { return }
                        self.recRunning = nil
                        self.recCache = (sig, r.items, r.personal)
                        self.memo["foryou"] = nil
                        self.objectWillChange.send()
                    }
                }
            }
            return recCache.map { ($0.items, $0.personal) } ?? ([], false)
        }
    }
    private var recRunning: Int?

    func hideContinue(_ e: ProgressEntry) {
        let key = "hiddenContinue" + profile.suffix
        data.setStringSet("couchpotato", key, data.stringSet("couchpotato", key).union([e.item.key]))
        syncSoon()
    }

    // MARK: TVs in the Wi-Fi

    /// The TV picked last first.
    var orderedTVs: [TvDevice] {
        tvBrowser.devices.sorted { a, b in (a.name == preferredTV ? 0 : 1, a.name) < (b.name == preferredTV ? 0 : 1, b.name) }
    }

    func playOnTV(_ body: [String: Any], on tv: TvDevice) {
        preferredTV = tv.name
        Task {
            do {
                try await tv.post("/play", body)
            } catch {
                notice = "Am Fernseher „\(tv.name)“ ging das nicht: \(error.localizedDescription)"
            }
        }
    }

    func tvBody(channel c: LiveChannel) -> [String: Any] { ["kind": "live", "id": c.id, "cat": c.cat ?? ""] }

    func tvBody(movie e: Entry) -> [String: Any] {
        let p = progress("vod:\(e.itemId)")
        return ["kind": "movie", "id": e.itemId, "pos": Int64((p?.position ?? 0) * 1000), "dur": Int64((p?.duration ?? 0) * 1000)]
    }

    func tvBody(episode e: Episode, series s: SeriesInfo) -> [String: Any] {
        let p = progress("ep:\(e.id)")
        return ["kind": "episode", "series": s.id, "ep": e.id, "pos": Int64((p?.position ?? 0) * 1000), "dur": Int64((p?.duration ?? 0) * 1000)]
    }

    func tvBody(progress e: ProgressEntry) -> [String: Any] {
        if e.item.kind == "episode", let sid = e.item.seriesId {
            return ["kind": "episode", "series": sid, "ep": e.item.streamId, "pos": Int64(e.position * 1000), "dur": Int64(e.duration * 1000)]
        }
        return ["kind": "movie", "id": e.item.streamId, "pos": Int64(e.position * 1000), "dur": Int64(e.duration * 1000)]
    }

    // MARK: login & household

    func setLogin(_ new: XtreamLogin?) async -> String? {
        guard let new else {
            XtreamLogin.save(nil)
            login = nil
            return nil
        }
        do {
            let status = try await XtreamClient(login: new).checkLogin()
            let changed = new.base != login?.base || new.user != login?.user
            if changed { await RequestGate.shared.clearBlock() }
            XtreamLogin.save(new)
            login = new
            registerProvider(new)   // AP-4.5
            if changed && catalog.source == "Anbieter" {
                await catalogStore.clear()
                await titles.clear()
                catalog = .empty
            }
            await refreshCatalog(force: false, background: false)
            return status
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    func join(code: String) async -> Bool {
        do {
            let share = try await household.join(code: code)
            if login == nil, let share { pendingIptv = share.login }   // asked first, never taken silently
            tvBrowser.start(linkKey: household.linkKey)
            objectWillChange.send()
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func leaveHousehold() {
        household.leave()
        tvBrowser.start(linkKey: nil)
        profileId = "main"
    }

    func syncSoon(after seconds: Double = 4) {
        guard household.linked else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow(quiet: true)
        }
    }

    func syncNow(quiet: Bool) async {
        guard household.linked else { return }
        do {
            let share = try await household.sync()
            if login == nil, let share, pendingIptv == nil, !quiet { pendingIptv = share.login }
            objectWillChange.send()
        } catch {
            if !quiet { notice = error.localizedDescription }
        }
    }

    // MARK: Weiterschauen vom Fernseher

    /// Looks for something to continue here: a linked TV playing right now (same Wi-Fi), or what a TV
    /// handed over when it was stopped or switched off (household sync).
    func checkHandoff() async {
        guard vod == nil, !liveFullscreen, login != nil else { handoff = nil; return }
        let seen = UserDefaults.standard.double(forKey: "handoffSeen")
        let dismissedKey = UserDefaults.standard.string(forKey: "handoffDismissedLive")

        // 1. a TV in the same Wi-Fi is playing right now
        for tv in orderedTVs {
            guard let s = try? await tv.getJSON("/state"), s["screen"] as? String == "player",
                  let o = s["item"] as? [String: Any], let item = PlayItem(json: o) else { continue }
            let paused = s["paused"] as? Bool ?? false
            if dismissedKey == "\(tv.name)|\(item.key)" { continue }
            handoff = HandoffOffer(item: item, position: ((s["pos"] as? NSNumber)?.doubleValue ?? 0) / 1000,
                                   duration: ((s["dur"] as? NSNumber)?.doubleValue ?? 0) / 1000,
                                   from: tv.name, at: Date(), tv: tv, tvPlaying: !paused)
            return
        }

        // 2. what a TV handed over when it stopped (at most 3 hours ago, this profile)
        guard let raw = data.string(Handoff.file, Handoff.key),
              let o = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              let item = PlayItem(json: o) else { handoff = nil; return }
        let atMs = (o["at"] as? NSNumber)?.doubleValue ?? 0
        let at = Date(timeIntervalSince1970: atMs / 1000)
        let position = ((o["pos"] as? NSNumber)?.doubleValue ?? 0) / 1000
        guard atMs > seen, Date().timeIntervalSince(at) < 3 * 3600,
              (o["profile"] as? String).map({ $0 == profile.id }) ?? true,
              // already continued on this iPhone since then
              (progress(item.key)?.updatedAt ?? .distantPast) < at.addingTimeInterval(30) else { handoff = nil; return }
        handoff = HandoffOffer(item: item, position: position, duration: ((o["dur"] as? NSNumber)?.doubleValue ?? 0) / 1000,
                               from: o["from"] as? String ?? "Fernseher", at: at, tv: nil, tvPlaying: false)
    }

    /// Continue here – a few seconds earlier, so nothing is missed. A TV still playing is paused.
    func takeHandoff() {
        guard let h = handoff else { return }
        handoff = nil
        remember(h)
        if let tv = h.tv, h.tvPlaying { Task { try? await tv.post("/key", ["k": "playpause"]) } }
        let start = max(h.position - 5, 0)
        if h.item.kind == "live" {
            let all = allChannels
            guard let ch = all.first(where: { $0.id == h.item.streamId }) else {
                notice = "„\(h.item.title)“ gibt es in deiner Senderliste hier nicht."; return
            }
            let list = all.filter { $0.cat == ch.cat }
            startLive(list.isEmpty ? [ch] : list, at: ch, category: "Live-TV", fullscreen: true)
        } else if h.item.kind == "episode", let sid = h.item.seriesId, let series = entry(Entry.series, sid) {
            Task {
                if let info = try? await titles.series(series, tv: orderedTVs.first, client: client),
                   let ep = info.episodes.first(where: { $0.id == h.item.streamId }) {
                    playEpisode(ep, of: info, from: start)
                } else {
                    play(h.item, from: start)
                }
            }
        } else {
            play(h.item, from: start)
        }
    }

    func dismissHandoff() {
        guard let h = handoff else { return }
        handoff = nil
        remember(h)
    }

    private func remember(_ h: HandoffOffer) {
        if let tv = h.tv {
            UserDefaults.standard.set("\(tv.name)|\(h.item.key)", forKey: "handoffDismissedLive")
        } else {
            UserDefaults.standard.set(h.at.timeIntervalSince1970 * 1000, forKey: "handoffSeen")
        }
    }

    func becameActive() async {
        tvBrowser.start(linkKey: household.linkKey)
        defer { updateWidget() }
        // always fetch on opening: a TV that was just switched off has handed over what it was playing
        if household.linked, Date().timeIntervalSince(household.lastSync ?? .distantPast) > 10 { await syncNow(quiet: true) }
        await checkHandoff()
        // give Bonjour a moment to find a TV before asking the provider
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        await refreshCatalog(force: false, background: true)
    }
}

/// Free test streams (Apple's HLS examples) – lets anyone, including App Review, try the app without an IPTV account.
enum DemoSource {
    static let categories = [LiveCategory(id: "demo", name: "Demo")]
    static let channels = [
        LiveChannel(id: -1, name: "Demo · HLS fMP4", logo: nil, cat: "demo"),
        LiveChannel(id: -2, name: "Demo · HLS 16:9", logo: nil, cat: "demo"),
    ]

    static func url(_ id: Int64) -> URL? {
        switch id {
        case -1: return URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")
        case -2: return URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")
        default: return nil
        }
    }
}
