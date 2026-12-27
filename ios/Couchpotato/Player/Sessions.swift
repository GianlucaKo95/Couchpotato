import Foundation
import SwiftUI

/// Live TV: one channel at a time through the timeshift buffer (pause, rewind up to 5 minutes, back to live),
/// zapping within the list, programme guide of the channel. Preview in the list and full screen share it –
/// switching between them doesn't open a second connection to the provider.
@MainActor
final class LiveSession: ObservableObject {
    let engine = PlayerEngine()
    let categoryName: String
    @Published private(set) var channels: [LiveChannel]
    @Published private(set) var index: Int
    @Published private(set) var epg: [EpgEntry] = []
    @Published private(set) var behind: TimeInterval = 0
    @Published private(set) var span: TimeInterval = 0
    @Published private(set) var previous: LiveChannel?

    private weak var model: AppModel?
    private var buffer: TimeshiftBuffer?
    private var startWall: TimeInterval = Date().timeIntervalSince1970
    private var ticker: Timer?
    private var epgTask: Task<Void, Never>?

    // MARK: AP-4.4 – a second channel in a small window (accounts with 2+ connections)

    @Published private(set) var second: LiveChannel?
    @Published private(set) var soundOnSecond = false
    let secondEngine = PlayerEngine()

    func startSecond(_ c: LiveChannel) {
        guard let model else { return }
        let known = UserDefaults.standard.integer(forKey: "cp.maxConnections")
        if known == 1 { model.notice = "Dein Zugang erlaubt nur einen Sender gleichzeitig"; return }
        Task { @MainActor in
            if known == 0 {
                _ = try? await model.client?.checkLogin()   // one request, by hand
                if UserDefaults.standard.integer(forKey: "cp.maxConnections") < 2 {
                    model.notice = "Dein Zugang erlaubt nur einen Sender gleichzeitig"; return
                }
            }
            guard let url = model.client?.liveURL(c.id) else { return }
            second = c
            secondEngine.open(url)
            setSound(onSecond: false)
        }
    }

    func stopSecond() {
        secondEngine.stop()
        second = nil
        setSound(onSecond: false)
    }

    func setSound(onSecond: Bool) {
        soundOnSecond = onSecond && second != nil
        engine.setMuted(soundOnSecond)
        secondEngine.setMuted(!soundOnSecond)
    }

    init(model: AppModel, channels: [LiveChannel], index: Int, category: String) {
        self.model = model
        self.channels = channels
        self.index = min(max(index, 0), max(channels.count - 1, 0))
        categoryName = category
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tune(self.index)
    }

    var current: LiveChannel { channels[index] }
    var canRewind: Bool { buffer != nil }
    var atLive: Bool { behind < 8 }
    var nextChannel: LiveChannel? { channels.isEmpty ? nil : channels[(index + 1) % channels.count] }
    var previousChannel: LiveChannel? { channels.isEmpty ? nil : channels[(index - 1 + channels.count) % channels.count] }
    var now: EpgEntry? { epg.first { $0.isNow } }

    func tune(_ i: Int) {
        guard let model, channels.indices.contains(i) else { return }
        if i != index { previous = current; reconnects = 0; retryAt = nil }
        index = i
        let c = channels[i]
        buffer?.stop()
        buffer = nil
        epg = []
        if c.id < 0 {
            if let url = DemoSource.url(c.id) { engine.open(url) }
        } else if Prefs.timeshiftMinutes == 0, let ts = model.client?.liveTSURL(c.id) {
            engine.open(ts)   // timeshift switched off: straight from the provider
        } else if let ts = model.client?.liveTSURL(c.id) {
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("timeshift", isDirectory: true)
            let b = TimeshiftBuffer(url: ts, directory: dir).start()
            buffer = b
            if let local = LoopbackServer.shared.serve(b, from: 0) { engine.open(local) } else { engine.open(ts) }
        } else {
            model.notice = "Zum Abspielen auf dem iPhone braucht es den IPTV-Zugang (Einstellungen)."
            return
        }
        startWall = Date().timeIntervalSince1970
        behind = 0
        model.rememberWatched(c)
        loadEpg()
    }

    func zap(_ delta: Int) {
        guard !channels.isEmpty else { return }
        tune((index + delta + channels.count) % channels.count)
    }

    func backToPrevious() {
        guard let p = previous, let i = channels.firstIndex(where: { $0.id == p.id }) else { return }
        tune(i)
    }

    /// Rewind (negative) or forward within the buffer.
    func shift(by delta: TimeInterval) { seek(behind: behind - delta) }

    /// Plays from [seconds] behind live.
    func seek(behind target: TimeInterval) {
        guard let b = buffer else { return }
        let t = min(max(target, 0), min(TimeshiftBuffer.keep, b.span))
        if t < 8 { goLive(); return }
        let (offset, wall) = b.offset(at: t)
        guard let url = LoopbackServer.shared.serve(b, from: offset) else { return }
        engine.open(url)
        startWall = wall
        behind = Date().timeIntervalSince1970 - wall
    }

    func goLive() {
        guard let b = buffer, let url = LoopbackServer.shared.serve(b, from: b.offset(at: 2).offset) else { return }
        engine.open(url)
        startWall = Date().timeIntervalSince1970 - 2
        behind = 0
    }

    private var reconnects = 0
    private var retryAt: Date?

    /// AP-1.6 – the stream broke off: the same channel again after 3, 8, 20 s (zapping stays possible).
    private func watchConnection() {
        if engine.playing { reconnects = 0; retryAt = nil; return }
        guard engine.failed else { return }
        if let at = retryAt {
            if Date() >= at { retryAt = nil; tune(index) }
            return
        }
        let waits: [TimeInterval] = [3, 8, 20]
        guard reconnects < waits.count else { return }
        retryAt = Date().addingTimeInterval(waits[reconnects])
        model?.notice = "Verbindung weg – neuer Versuch in \(Int(waits[reconnects])) s"
        reconnects += 1
    }

    private func tick() {
        watchConnection()
        span = buffer?.span ?? 0
        if buffer != nil {
            behind = max(0, Date().timeIntervalSince1970 - startWall - engine.time)
        }
        if let n = now, Date() >= n.stop { loadEpg() }
    }

    private func loadEpg() {
        epgTask?.cancel()
        let id = current.id
        guard id > 0, Prefs.loadEpg, let model else { return }
        epgTask = Task {
            // a moment of patience while zapping: only the channel you stay on costs a request
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            let list = await model.epgStore.load(id, tv: model.orderedTVs.first, client: model.client)
            if !Task.isCancelled, current.id == id { epg = list }
        }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        epgTask?.cancel()
        if second != nil { secondEngine.stop(); second = nil }
        engine.stop()
        buffer?.stop()
        buffer = nil
    }
}

/// A film or an episode (and the episodes that follow), with "Weiterschauen" every 10 seconds.
@MainActor
final class VodSession: ObservableObject {
    let engine = PlayerEngine()
    @Published private(set) var item: PlayItem
    @Published private(set) var queue: [PlayItem]
    /// AP-1.7 – like the TVs: 25 s before the end the next episode with a 10 s countdown;
    /// after 3 episodes in a row without touching the screen "Schaust du noch?" instead.
    @Published private(set) var upNextIn: Int?
    @Published private(set) var stillWatching = false
    /// AP-4.2 – "Intro überspringen": where it jumps to while shown.
    @Published private(set) var introTarget: Double?
    private var introFor: String?
    private var introHideAt = Date.distantPast
    private var upNextFor: String?
    private var autoInARow = 0
    private var ticker: Timer?
    private weak var model: AppModel?
    private var saver: Timer?

    init?(model: AppModel, item: PlayItem, start: Double, queue: [PlayItem]) {
        guard let url = model.streamURL(item) else { return nil }
        self.model = model
        self.item = item
        self.queue = queue
        engine.onEnd = { [weak self] in self?.finished() }
        engine.open(url, at: start)
        saver = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.save() }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.upNextTick(); self?.introTick() }
        }
    }

    private func upNextTick() {
        guard queue.first != nil, engine.length > 60, engine.playing else { return }
        let left = engine.length - engine.time
        if left > 25 { if upNextIn != nil { upNextIn = nil }; return }
        if upNextIn == nil {
            guard upNextFor != item.key else { return }   // dismissed for this episode
            upNextFor = item.key
            stillWatching = autoInARow >= 3
            upNextIn = 10
            return
        }
        guard !stillWatching, let s = upNextIn else { return }
        if s <= 1 { autoInARow += 1; upNextIn = nil; playNext() } else { upNextIn = s - 1 }
    }

    /// During a learned intro, otherwise 10 s near the start (jump +85 s).
    private func introTick() {
        guard item.kind == "episode", let sid = item.seriesId, engine.length > 60, upNextIn == nil else { introTarget = nil; return }
        let pos = engine.time, mark = model?.learnedIntro(sid)
        let from = mark.map { max(0, $0.from - 2) } ?? 15, to = mark?.to ?? 25
        let inWindow = pos >= from && pos < max(to - 3, from + 1)
        let win = "\(item.key):\(from)"
        if inWindow && introFor != win {
            introFor = win
            introTarget = mark?.to ?? pos + 85
            introHideAt = Date().addingTimeInterval(mark != nil ? max(to - pos, 1) : 10)
        } else if introTarget != nil && (!inWindow || Date() > introHideAt) {
            introTarget = nil
        }
    }

    func skipIntro() {
        guard let t = introTarget else { return }
        introTarget = nil
        engine.seek(to: t)
    }

    /// AP-4.1 – only when asked: costs one of the daily downloads.
    func loadOpenSubtitles() {
        guard let model else { return }
        let current = item
        let pref = UserDefaults.standard.string(forKey: "cp.textLang." + (UserDefaults.standard.string(forKey: "cp.profile") ?? "main")) ?? ""
        let lang = pref.count >= 2 && pref != "off" ? String(pref.prefix(2)) : "de"
        model.notice = "Suche Untertitel …"
        Task { @MainActor in
            do {
                let found = try await OpenSubtitles.fetch(current, model: model, lang: lang)
                guard self.item == current else { return }
                engine.addSubtitle(found.file)
                model.notice = "Untertitel geladen" + (found.name.isEmpty ? "" : " · \(found.name)")
            } catch {
                model.notice = error.localizedDescription
            }
        }
    }

    /// The user jumped on the timeline – teaches where the intro ends.
    func userSeek(from: Double, to: Double) {
        guard item.kind == "episode", let sid = item.seriesId else { return }
        model?.observeIntro(sid, episode: item.key, from: from, to: to)
    }

    /// Somebody touched the screen: no "Schaust du noch?" for a while.
    func userActive() { autoInARow = 0 }

    func playNextNow() { autoInARow = 0; upNextIn = nil; playNext() }

    func dismissUpNext() { autoInARow = 0; upNextIn = nil }

    var next: PlayItem? { queue.first }

    func save() {
        guard engine.time > 1, engine.length > 0 else { return }
        model?.saveProgress(item, position: engine.time, duration: engine.length, next: queue.first)
    }

    func playNext() {
        guard let model, let n = queue.first, let url = model.streamURL(n) else { return }
        upNextIn = nil
        save()
        item = n
        queue.removeFirst()
        engine.onEnd = { [weak self] in self?.finished() }
        engine.open(url)
    }

    private func finished() {
        if engine.length > 0 { model?.saveProgress(item, position: engine.length, duration: engine.length, next: queue.first) }
        if queue.isEmpty || (stillWatching && upNextIn != nil) { model?.closeVod() } else { playNext() }
    }

    func stop() {
        save()
        saver?.invalidate()
        saver = nil
        ticker?.invalidate()
        ticker = nil
        engine.stop()
    }
}
