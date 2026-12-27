import SwiftUI

// MARK: - Live

/// Live like on Fire TV: ▲▼ switch channels, OK opens the channel list, ◀▶ go back and forth in the
/// paused live picture (timeshift), ⏯ pauses, Menu closes. A bar with now/next after every switch.
struct TVLivePlayer: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: LiveSession
    @ObservedObject private var guide = GuideStore.shared
    @State private var panel: Panel?
    @State private var bar = true
    @State private var barTask: Task<Void, Never>?
    @FocusState private var rootFocused: Bool

    enum Panel { case channels, tracks }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TVEngineView(engine: session.engine)
            if bar && panel == nil { infoBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
            if panel == .channels { channelPanel.transition(.move(edge: .leading)) }
            if panel == .tracks { TVTracksPanel(engine: session.engine) { panel = nil } }
            if !session.atLive && panel == nil {
                Text("Zeitversetzt −\(tvClock(session.behind))").font(.system(size: 24, weight: .semibold))
                    .padding(.horizontal, 18).padding(.vertical, 8).background(.black.opacity(0.6), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(60)
            }
        }
        .animation(.easeOut(duration: 0.2), value: panel)
        .animation(.easeOut(duration: 0.2), value: bar)
        .focusable(panel == nil)
        .focused($rootFocused)
        .onAppear { rootFocused = true; flashBar() }
        .onMoveCommand { d in
            guard panel == nil else { return }
            switch d {
            case .up: session.zap(-1); flashBar()
            case .down: session.zap(1); flashBar()
            case .left: if session.canRewind { session.shift(by: -10); flashBar() }
            case .right: if !session.atLive { session.shift(by: 10); flashBar() } else { flashBar() }
            @unknown default: break
            }
        }
        .onPlayPauseCommand { session.engine.toggle(); flashBar() }
        .onTapGesture { if panel == nil { panel = .channels } }
        .onLongPressGesture(minimumDuration: 0.6) { if panel == nil { panel = .tracks } }
        .onExitCommand {
            if panel != nil { panel = nil; rootFocused = true }
            else { model.stopLive() }
        }
        .onChange(of: panel) { _, p in if p == nil { rootFocused = true } }
        .onDisappear { barTask?.cancel() }
    }

    private func flashBar() {
        bar = true
        barTask?.cancel()
        barTask = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { bar = false } }
    }

    private var infoBar: some View {
        let c = session.current
        let shows = guide.shows(for: c.id).filter { $0.stop > Date() }
        let now = shows.first, next = shows.dropFirst().first
        return HStack(alignment: .center, spacing: 28) {
            ChannelLogo(channel: c, size: 110)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Text("\(session.index + 1)").font(.system(size: 28, weight: .medium).monospacedDigit()).foregroundStyle(Theme.muted)
                    Text(c.name).font(.system(size: 40, weight: .bold)).lineLimit(1)
                    if model.isFavorite(c) { Image(systemName: "star.fill").foregroundStyle(Theme.accent) }
                }
                if let now {
                    Text("\(now.start.formatted(date: .omitted, time: .shortened)) – \(now.stop.formatted(date: .omitted, time: .shortened))  \(now.title)")
                        .font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    TVProgressLine(fraction: Date().timeIntervalSince(now.start) / max(now.stop.timeIntervalSince(now.start), 1)).frame(width: 520).clipShape(Capsule())
                } else if let e = session.now {
                    Text("\(e.times)  \(e.title)").font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    TVProgressLine(fraction: e.progress).frame(width: 520).clipShape(Capsule())
                }
                if let next { Text("Danach \(next.start.formatted(date: .omitted, time: .shortened))  \(next.title)").font(.system(size: 24)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text("OK  Senderliste").font(.system(size: 20)).foregroundStyle(Theme.faint)
                Text("▲▼  Sender · ◀▶  zurück/vor").font(.system(size: 20)).foregroundStyle(Theme.faint)
                Text("lange OK  Ton & Untertitel").font(.system(size: 20)).foregroundStyle(Theme.faint)
            }
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 60).padding(.vertical, 36)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var channelPanel: some View {
        TVPanel(width: 700) {
            HStack(spacing: 14) {
                Text(session.categoryName).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer()
                TVPill(label: model.isFavorite(session.current) ? "Favorit" : "Favorit", selected: model.isFavorite(session.current), icon: model.isFavorite(session.current) ? "star.fill" : "star") {
                    model.toggleFavorite(session.current)
                }
                TVPill(label: "Ton", icon: "captions.bubble") { panel = .tracks }
            }
            .padding(.horizontal, 30).padding(.bottom, 20)
            .focusSection()
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(session.channels.enumerated()), id: \.element.id) { i, c in
                            TVListRow(title: "\(i + 1)  \(c.name)", subtitle: guide.shows(for: c.id).first { $0.start <= Date() && $0.stop > Date() }?.title,
                                      checked: i == session.index, leading: { ChannelLogo(channel: c, size: 56) }) {
                                if i != session.index { session.tune(i) }
                                panel = nil
                                flashBar()
                            }
                            .id(c.id)
                            .prefersDefaultFocus(i == session.index, in: ns)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onAppear { proxy.scrollTo(session.current.id, anchor: .center) }
            }
            .focusScope(ns)
        }
    }

    @Namespace private var ns
}

// MARK: - Films & series

/// Films and series like on Fire TV: ◀▶ jump 10 s (held: faster), ⏯ pause, OK shows the controls
/// with Ton & Untertitel and the next episode; "Intro überspringen" and the next-episode countdown.
struct TVVodPlayer: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: VodSession
    @ObservedObject private var engine: PlayerEngine
    @State private var controls = false
    @State private var tracks = false
    @State private var hideTask: Task<Void, Never>?
    @State private var seekFrom: Double?
    @State private var seekTask: Task<Void, Never>?
    @State private var pending: Double?
    @FocusState private var rootFocused: Bool

    init(session: VodSession) {
        _session = ObservedObject(wrappedValue: session)
        _engine = ObservedObject(wrappedValue: session.engine)
    }

    private var overlayUp: Bool { controls || tracks || session.introTarget != nil || session.upNextIn != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TVEngineView(engine: engine)
            if engine.buffering { ProgressView().scaleEffect(1.6) }
            if controls || pending != nil { controlBar.transition(.opacity) }
            if let t = session.introTarget, !controls, !tracks {
                TVActionButton(label: "Intro überspringen", icon: "forward.fill", primary: true) { _ = t; session.skipIntro() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 90).padding(.bottom, 110)
            }
            if let s = session.upNextIn, let n = session.next, !tracks { upNext(n, seconds: s) }
            if tracks { TVTracksPanel(engine: engine, search: { session.loadOpenSubtitles() }) { tracks = false } }
        }
        .animation(.easeOut(duration: 0.2), value: controls)
        .focusable(!overlayUp)
        .focused($rootFocused)
        .onAppear { rootFocused = true }
        .onMoveCommand { d in
            guard !overlayUp || (pending != nil && !controls) else { return }
            switch d {
            case .left: jump(-10)
            case .right: jump(10)
            case .up, .down: showControls()
            @unknown default: break
            }
        }
        .onPlayPauseCommand { engine.toggle(); session.userActive(); showControls() }
        .onTapGesture { if !overlayUp { showControls() } }
        .onExitCommand {
            if tracks { tracks = false }
            else if controls { controls = false; rootFocused = true }
            else { model.closeVod() }
        }
        .onChange(of: overlayUp) { _, up in if !up { rootFocused = true } }
        .onDisappear { hideTask?.cancel(); seekTask?.cancel() }
    }

    private func showControls() {
        controls = true
        hideTask?.cancel()
        hideTask = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled && !tracks { controls = false } }
    }

    /// Jumps add up while pressed; the player seeks once they settle (and the intro learns from it).
    private func jump(_ delta: Double) {
        session.userActive()
        if seekFrom == nil { seekFrom = engine.time }
        let target = min(max((pending ?? engine.time) + delta, 0), max(engine.length - 2, 0))
        pending = target
        seekTask?.cancel()
        seekTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let to = pending else { return }
            if let from = seekFrom { session.userSeek(from: from, to: to) }
            engine.seek(to: to)
            seekFrom = nil
            pending = nil
        }
    }

    private var controlBar: some View {
        let pos = pending ?? engine.time
        let len = max(engine.length, 1)
        return VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(session.item.title).font(.system(size: 44, weight: .bold)).lineLimit(1)
            if let s = session.item.subtitle { Text(s).font(.system(size: 26)).foregroundStyle(Theme.muted).lineLimit(1) }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25))
                    Capsule().fill(Theme.accent).frame(width: g.size.width * min(pos / len, 1))
                }
            }
            .frame(height: 10)
            HStack {
                Text(tvClock(pos)).monospacedDigit()
                Spacer()
                Text("−" + tvClock(max(len - pos, 0))).monospacedDigit()
            }
            .font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.muted)
            if controls {
                HStack(spacing: 20) {
                    TVActionButton(label: engine.playing ? "Pause" : "Weiter", icon: engine.playing ? "pause.fill" : "play.fill", primary: true) { engine.toggle(); showControls() }
                    TVActionButton(label: "−10 s", icon: "gobackward.10") { jump(-10); showControls() }
                    TVActionButton(label: "+10 s", icon: "goforward.10") { jump(10); showControls() }
                    TVActionButton(label: "Ton & Untertitel", icon: "captions.bubble") { tracks = true }
                    TVActionButton(label: engine.rate == 1 ? "Tempo 1×" : String(format: "Tempo %g×", engine.rate), icon: "gauge.with.dots.needle.67percent") {
                        let steps: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
                        engine.rate = steps[((steps.firstIndex(of: engine.rate) ?? 2) + 1) % steps.count]
                        showControls()
                    }
                    if session.next != nil { TVActionButton(label: "Nächste Folge", icon: "forward.end.fill") { session.playNextNow() } }
                }
                .focusSection()
            }
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 90).padding(.bottom, 70)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom).ignoresSafeArea())
    }

    private func upNext(_ n: PlayItem, seconds: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(session.stillWatching ? "Schaust du noch?" : "Nächste Folge").font(.system(size: 24)).foregroundStyle(Theme.muted)
            Text(n.title).font(.system(size: 32, weight: .bold)).lineLimit(1)
            if let s = n.subtitle { Text(s).font(.system(size: 24)).foregroundStyle(Theme.muted).lineLimit(1) }
            HStack(spacing: 18) {
                TVActionButton(label: session.stillWatching ? "Weiterschauen" : "Jetzt abspielen · \(seconds) s", icon: "play.fill", primary: true) { session.playNextNow() }
                TVActionButton(label: session.stillWatching ? "Aufhören" : "Abspann") { session.dismissUpNext() }
            }
        }
        .foregroundStyle(Theme.text)
        .padding(36)
        .background(Theme.panel.opacity(0.96), in: RoundedRectangle(cornerRadius: 24))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 80).padding(.bottom, 80)
        .focusSection()
    }
}

// MARK: - shared

/// The video of an engine, full screen.
struct TVEngineView: View {
    @ObservedObject var engine: PlayerEngine
    var body: some View {
        PlayerSurface(engine: engine).ignoresSafeArea()
            .overlay { if engine.showInfo { info } }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(engine.infoLines, id: \.self) { Text($0) }
        }
        .font(.system(size: 22, design: .monospaced)).foregroundStyle(.white)
        .padding(24).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(60)
    }
}

/// Ton & Untertitel (and picture format, stream info), at the right like on Fire TV.
struct TVTracksPanel: View {
    @ObservedObject var engine: PlayerEngine
    var search: (() -> Void)? = nil
    let close: () -> Void

    var body: some View {
        TVPanel(width: 640, edge: .trailing) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    header("Tonspur")
                    ForEach(engine.audioTracks) { t in TVListRow(title: t.name, checked: t.selected) { engine.selectAudio(t.id) } }
                    header("Untertitel")
                    TVListRow(title: "Aus", checked: engine.subtitlesOff) { engine.selectText(nil) }
                    ForEach(engine.textTracks) { t in TVListRow(title: t.name, checked: t.selected) { engine.selectText(t.id) } }
                    if let search { TVListRow(title: "Untertitel suchen (OpenSubtitles)") { search(); close() } }
                    header("Bild")
                    ForEach(PictureFit.allCases, id: \.self) { f in TVListRow(title: f.label, checked: engine.fit == f) { engine.fit = f } }
                    TVListRow(title: "Stream-Info", checked: engine.showInfo) { engine.showInfo.toggle() }
                }
                .padding(.horizontal, 20)
            }
        }
        .focusSection()
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.faint).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 6)
    }
}
