import AVKit
import Combine
import SwiftUI

// MARK: building blocks

/// Round transport button like on the TV: ±10 s and play/pause in rings.
/// AP-1.7 – "Nächste Folge in 10 s" / "Schaust du noch?" in the corner.
struct UpNextCard: View {
    @ObservedObject var session: VodSession
    let next: PlayItem
    let seconds: Int

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    Text(session.stillWatching ? "Schaust du noch?" : "Nächste Folge").font(.subheadline).foregroundStyle(Theme.muted)
                    Text(next.subtitle ?? next.title).font(Theme.heading(19)).lineLimit(2)
                    HStack(spacing: 10) {
                        Button { session.playNextNow() } label: {
                            Text(session.stillWatching ? "Weiterschauen" : "Jetzt abspielen · \(seconds) s")
                        }
                        .buttonStyle(AccentButton())
                        Button(session.stillWatching ? "Aufhören" : "Abspann") { session.dismissUpNext() }
                            .buttonStyle(.glass)
                    }
                }
                .foregroundStyle(Theme.text)
                .padding(18)
                .frame(maxWidth: 380, alignment: .leading)
                .background(Theme.panel.opacity(0.94), in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .padding(24)
    }
}

/// AP-1.5 – what is actually playing (small, top left).
struct StreamInfo: View {
    @ObservedObject var engine: PlayerEngine

    var body: some View {
        VStack {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(engine.infoLines, id: \.self) { Text($0) }
                }
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(.white)
                .padding(10)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                Spacer()
            }
            Spacer()
        }
        .padding(.top, 70).padding(.leading, 20)
        .allowsHitTesting(false)
    }
}

struct RingButton: View {
    let icon: String
    var size: CGFloat = 64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.4, weight: .medium))
        }
        .buttonStyle(GlassCircle(size: size))
    }
}

/// Thick progress bar with a big thumb you can grab with the thumb.
struct Scrubber: View {
    let value: Double            // 0…1
    var tint: Color = Theme.accent
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { g in
            let v = dragging ?? value
            let x = g.size.width * min(max(v, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18)).frame(height: 6)
                Capsule().fill(tint).frame(width: max(x, 0), height: 6)
                Capsule().fill(.white).frame(width: 46, height: 30)
                    .shadow(radius: 3)
                    .offset(x: min(max(x - 23, 0), g.size.width - 46))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let f = min(max(d.location.x / g.size.width, 0), 1)
                    dragging = f
                    onScrub(f)
                }
                .onEnded { d in
                    let f = min(max(d.location.x / g.size.width, 0), 1)
                    dragging = nil
                    onCommit(f)
                })
        }
        .frame(height: 36)
    }
}

/// Panel sliding in from the right (sideways) or up from the bottom (upright).
struct SidePanel<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.verticalSizeClass) private var vertical

    var body: some View {
        let landscape = vertical == .compact
        let panel = VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)) }
                    .buttonStyle(GlassCircle(size: 40))
            }
            .padding(.horizontal, 22).padding(.top, 14)
            ScrollView { VStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, 22).padding(.bottom, 24) }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
        if landscape {
            HStack(spacing: 0) {
                Color.black.opacity(0.3).onTapGesture(perform: close)
                panel.frame(width: 400).padding(12)
            }
            .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            VStack(spacing: 0) {
                Color.black.opacity(0.3).onTapGesture(perform: close)
                panel.frame(maxHeight: 460).padding(8)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct PanelHeading: View {
    let text: String
    var body: some View { Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.faint).padding(.top, 24).padding(.bottom, 4) }
}

struct PanelRow: View {
    let text: String
    var detail: String? = nil
    let checked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text).font(.body.weight(checked ? .semibold : .regular)).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer()
                if checked { Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.accent) }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
    }
}

/// Audio tracks, subtitles and how big they are.
struct TracksPanel: View {
    @ObservedObject var engine: PlayerEngine
    var search: (() -> Void)? = nil      // AP-4.1 – films & series only
    let close: () -> Void

    var body: some View {
        SidePanel(title: "Audio & Untertitel", close: close) {
            PanelHeading(text: "Tonspur")
            let audio = engine.audioTracks
            if audio.isEmpty { Text("Nur eine Tonspur").foregroundStyle(Theme.muted).padding(.vertical, 8) }
            ForEach(audio) { t in PanelRow(text: t.name, checked: t.selected) { engine.selectAudio(t.id) } }
            PanelHeading(text: "Untertitel")
            PanelRow(text: "Aus", checked: engine.subtitlesOff) { engine.selectText(nil) }
            ForEach(engine.textTracks) { t in PanelRow(text: t.name, checked: t.selected) { engine.selectText(t.id) } }
            if let search { PanelRow(text: "Untertitel suchen (OpenSubtitles)", checked: false) { search(); close() } }
            PanelHeading(text: "Untertitel-Darstellung")
            ForEach(SubtitleSize.allCases, id: \.self) { s in PanelRow(text: s.label, checked: engine.subtitleSize == s) { engine.subtitleSize = s } }
        }
    }
}

struct FitPanel: View {
    @ObservedObject var engine: PlayerEngine
    let close: () -> Void

    var body: some View {
        SidePanel(title: "Bildformat", close: close) {
            ForEach(PictureFit.allCases, id: \.self) { f in
                PanelRow(text: f.label, detail: detail(f), checked: engine.fit == f) { engine.fit = f }
            }
        }
    }

    private func detail(_ f: PictureFit) -> String {
        switch f {
        case .fit: return "Ganzes Bild, ggf. mit Rand"
        case .fill: return "Füllt den Bildschirm, Ränder werden abgeschnitten"
        case .wide: return "Erzwingt 16:9"
        }
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Theme.accent)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

func clock(_ s: Double) -> String {
    let t = Int(max(s, 0))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
}

/// Controls that disappear after a few seconds and come back with a tap.
@MainActor
final class ChromeVisibility: ObservableObject {
    @Published var shown = true
    private var task: Task<Void, Never>?
    var hold = false

    func poke() {
        withAnimation(.easeInOut(duration: 0.2)) { shown = true }
        task?.cancel()
        task = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled, !hold else { return }
            withAnimation(.easeInOut(duration: 0.3)) { shown = false }
        }
    }

    func toggle() { shown ? hide() : poke() }

    func hide() {
        task?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) { shown = false }
    }
}

// MARK: films & episodes

struct VodPlayerScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: VodSession
    @StateObject private var chrome = ChromeVisibility()
    @State private var panel: Panel?
    @State private var scrub: Double?

    enum Panel { case tracks, fit }

    var body: some View {
        let e = session.engine
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(engine: e).ignoresSafeArea().allowsHitTesting(false)
            // VLC's own video view swallows touches – a clear layer above it takes the taps
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .onTapGesture { session.userActive(); chrome.toggle() }
            if e.showInfo { StreamInfo(engine: e) }
            VodChrome(session: session, engine: e, chrome: chrome, scrub: $scrub, panel: $panel)
                .opacity(chrome.shown ? 1 : 0)
                .allowsHitTesting(chrome.shown)
            if e.buffering && !e.failed { ProgressView().tint(.white).scaleEffect(1.5).allowsHitTesting(false) }
            if e.failed { failure }
            if panel == .tracks { TracksPanel(engine: e, search: { session.loadOpenSubtitles() }) { withAnimation { panel = nil }; chrome.hold = false; chrome.poke() } }
            if panel == .fit { FitPanel(engine: e) { withAnimation { panel = nil }; chrome.hold = false; chrome.poke() } }
            if let s = session.upNextIn, let n = session.next { UpNextCard(session: session, next: n, seconds: s) }
            // AP-4.2 – like Netflix, bottom right
            if session.introTarget != nil && !chrome.shown {
                Button { session.skipIntro() } label: {
                    Text("Intro überspringen").font(.headline).padding(.horizontal, 18).padding(.vertical, 12)
                }
                .buttonStyle(.plain).foregroundStyle(.black).background(.white, in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 28).padding(.bottom, 36)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            chrome.poke()
        }
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text("Das lässt sich gerade nicht abspielen").font(Theme.heading(22))
            Text("Bitte versuch es später noch einmal.").foregroundStyle(Theme.muted)
            Button("Schließen") { model.closeVod() }.buttonStyle(AccentButton()).frame(width: 200)
        }
        .foregroundStyle(Theme.text)
        .padding(28).background(Theme.panel.opacity(0.9), in: RoundedRectangle(cornerRadius: 22))
    }
}

/// Bottom-row buttons: icon + title, or only the icon where the row is narrow (iPhone upright) –
/// titles never wrap letter by letter.
struct PlayerRowLabel: LabelStyle {
    let iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon.frame(minWidth: 24)
        } else {
            Label(configuration).lineLimit(1).fixedSize()
        }
    }
}

private struct VodChrome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @ObservedObject var session: VodSession
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var chrome: ChromeVisibility
    @Binding var scrub: Double?
    @Binding var panel: VodPlayerScreen.Panel?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { model.closeVod() } label: { Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)) }
                    .buttonStyle(GlassCircle(size: 44))
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.item.title).font(Theme.heading(24)).lineLimit(1)
                    if let s = session.item.subtitle { Text(s).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer()
                AirPlayButton().frame(width: 40, height: 40)
            }
            Spacer()
            HStack(spacing: 56) {
                RingButton(icon: "gobackward.10") { engine.seek(by: -10); chrome.poke() }
                RingButton(icon: engine.playing ? "pause.fill" : "play.fill", size: 84) { engine.toggle(); chrome.poke() }
                RingButton(icon: "goforward.10") { engine.seek(by: 10); chrome.poke() }
            }
            Spacer()
            if engine.length > 0 {
                Scrubber(value: engine.time / engine.length,
                         onScrub: { f in scrub = f * engine.length; chrome.hold = true; chrome.poke() },
                         onCommit: { f in session.userSeek(from: engine.time, to: f * engine.length); engine.seek(to: f * engine.length); scrub = nil; chrome.hold = false; chrome.poke() })
                HStack {
                    Text(clock(scrub ?? engine.time))
                    Spacer()
                    Text(clock(engine.length)).foregroundStyle(Theme.muted)
                }
                .font(.system(size: 17, weight: .medium, design: .monospaced))
            }
            HStack(spacing: 22) {
                Button { open(.tracks) } label: { Label("Audio & Untertitel", systemImage: "captions.bubble") }
                    .buttonStyle(.glass)
                Spacer()
                if let next = session.next {
                    Button { session.playNext() } label: { Label("Nächste Folge", systemImage: "forward.end") }
                        .buttonStyle(.glass)
                        .accessibilityHint(next.subtitle ?? next.title)
                }
                Button { open(.fit) } label: { Label("Bildformat", systemImage: "aspectratio") }
                    .buttonStyle(.glass)
                Menu {
                    Picker("Tempo", selection: $engine.rate) {
                        ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { r in Text(PlayerEngine.rateLabel(r)).tag(r) }
                    }
                    Button { engine.showInfo.toggle() } label: {
                        Label(engine.showInfo ? "Stream-Info ausblenden" : "Stream-Info zeigen", systemImage: "info.circle")
                    }
                } label: {
                    Label(engine.rate == 1 ? "Tempo" : PlayerEngine.rateLabel(engine.rate), systemImage: "speedometer")
                }
                .buttonStyle(.glass)
                if engine.pipPossible {
                    Button { engine.togglePictureInPicture() } label: { Image(systemName: "pip.enter").font(.system(size: 17, weight: .medium)) }
                        .buttonStyle(GlassCircle(size: 44))
                        .accessibilityLabel("Bild-in-Bild")
                }
            }
            .font(.system(size: 18, weight: .medium))
            .labelStyle(PlayerRowLabel(iconOnly: horizontal == .compact && vertical == .regular))
            .padding(.top, 10)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.15), .black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false))
    }

    private func open(_ p: VodPlayerScreen.Panel) {
        chrome.hold = true
        withAnimation(.easeInOut(duration: 0.25)) { panel = p }
    }
}

// MARK: live TV

struct LivePlayerScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: LiveSession
    @StateObject private var chrome = ChromeVisibility()
    @State private var panel: Panel?

    enum Panel { case channels, epg, tracks, fit }

    var body: some View {
        let e = session.engine
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(engine: e).ignoresSafeArea().allowsHitTesting(false)
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .onTapGesture { chrome.toggle() }
                .gesture(DragGesture(minimumDistance: 40).onEnded { d in
                    // swipe left/right: next/previous channel
                    if Prefs.swipeToZap, abs(d.translation.width) > abs(d.translation.height) { session.zap(d.translation.width < 0 ? 1 : -1); chrome.poke() }
                })
            if e.showInfo { StreamInfo(engine: e) }
            // AP-4.4 – second channel top right: tap = sound there, × = close
            if let c = session.second {
                ZStack(alignment: .topTrailing) {
                    PlayerSurface(engine: session.secondEngine).allowsHitTesting(false)
                    Color.clear.contentShape(Rectangle()).onTapGesture { session.setSound(onSecond: !session.soundOnSecond) }
                    HStack(spacing: 6) {
                        if session.soundOnSecond { Image(systemName: "speaker.wave.2.fill") }
                        Text(c.name).lineLimit(1)
                        Button { session.stopSecond() } label: { Image(systemName: "xmark") }
                    }
                    .font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: Capsule()).padding(6)
                }
                .frame(width: 220, height: 124)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(session.soundOnSecond ? Theme.accent : .white.opacity(0.3), lineWidth: 2))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 70).padding(.trailing, 16)
            }
            LiveChrome(session: session, engine: e, chrome: chrome, panel: $panel)
                .opacity(chrome.shown ? 1 : 0)
                .allowsHitTesting(chrome.shown)
            if e.buffering && !e.failed { ProgressView().tint(.white).scaleEffect(1.5).allowsHitTesting(false) }
            if e.failed {
                VStack(spacing: 10) {
                    Image(systemName: "info.circle").font(.system(size: 52)).foregroundStyle(Theme.accent)
                    Text("Dieser Sender ist derzeit nicht verfügbar").font(Theme.heading(22)).multilineTextAlignment(.center)
                    Text("Bitte versuch es später noch einmal oder wähl einen anderen Sender.").foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .foregroundStyle(Theme.text)
                .padding(28).background(Theme.panel.opacity(0.9), in: RoundedRectangle(cornerRadius: 22))
                .allowsHitTesting(false)
            }
            switch panel {
            case .channels: channelPanel
            case .epg: epgPanel
            case .tracks: TracksPanel(engine: e) { closePanel() }
            case .fit: FitPanel(engine: e) { closePanel() }
            case nil: EmptyView()
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            chrome.poke()
        }
    }

    private func closePanel() {
        withAnimation { panel = nil }
        chrome.hold = false
        chrome.poke()
    }

    private var channelPanel: some View {
        SidePanel(title: session.categoryName, close: closePanel) {
            ForEach(Array(session.channels.enumerated()), id: \.element.id) { i, c in
                Button {
                    session.tune(i)
                    closePanel()
                } label: {
                    HStack(spacing: 14) {
                        ChannelLogo(channel: c, size: 46)
                        Text(c.name).font(i == session.index ? Theme.heading(18) : .system(size: 17)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if i == session.index { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent) }
                    }
                    .padding(.vertical, 7)
                }
                .contextMenu {
                    if i != session.index && !model.profile.kid {
                        Button { session.startSecond(c); closePanel() } label: { Label("Als zweiten Sender daneben", systemImage: "rectangle.split.2x1") }
                    }
                }
            }
        }
    }

    private var epgPanel: some View {
        SidePanel(title: "Programm · \(session.current.name)", close: closePanel) {
            if session.epg.isEmpty {
                Text(session.current.id < 0 ? "Für Demo-Sender gibt es kein Programm." : "Für diesen Sender liegt gerade kein Programm vor.")
                    .foregroundStyle(Theme.muted).padding(.vertical, 12)
            }
            ForEach(session.epg) { p in EpgRow(entry: p) }
        }
    }
}

struct EpgRow: View {
    let entry: EpgEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.isNow ? "Jetzt" : entry.start.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(entry.isNow ? Theme.accent : Theme.faint)
                    .frame(width: 52, alignment: .leading)
                Text(entry.title).font(.body.weight(entry.isNow ? .semibold : .regular)).foregroundStyle(Theme.text).lineLimit(2)
            }
            if entry.isNow { ProgressView(value: entry.progress).tint(Theme.accent) }
            if let info = entry.info { Text(info).font(.footnote).foregroundStyle(Theme.muted).lineLimit(3) }
        }
        .padding(.vertical, 10)
    }
}

private struct LiveChrome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @ObservedObject var session: LiveSession
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var chrome: ChromeVisibility
    @Binding var panel: LivePlayerScreen.Panel?
    @State private var scrubBehind: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { model.liveFullscreen = false } label: { Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)) }
                    .buttonStyle(GlassCircle(size: 44))
                Text(session.categoryName).font(Theme.heading(24)).lineLimit(1)
                Spacer()
                ChannelLogo(channel: session.current, size: 44)
                Menu {
                    Button { open(.tracks) } label: { Label("Audio & Untertitel", systemImage: "captions.bubble") }
                    .buttonStyle(.glass)
                    Button { open(.fit) } label: { Label("Bildformat", systemImage: "aspectratio") }
                    Button { session.engine.showInfo.toggle() } label: { Label(session.engine.showInfo ? "Stream-Info ausblenden" : "Stream-Info zeigen", systemImage: "info.circle") }
                    .buttonStyle(.glass)
                    if session.previous != nil {
                        Button { session.backToPrevious() } label: { Label("Letzter Sender", systemImage: "arrow.uturn.backward") }
                    }
                    Button { model.toggleFavorite(session.current) } label: {
                        Label(model.isFavorite(session.current) ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: "star")
                    }
                    if session.second != nil {
                        Button { session.stopSecond() } label: { Label("Zweiten Sender schließen", systemImage: "xmark.rectangle") }
                    } else if !model.profile.kid {
                        Button { open(.channels) } label: { Label("Zweiter Sender: in der Senderliste lange drücken", systemImage: "rectangle.split.2x1") }
                    }
                } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: Circle()) }
            }
            Spacer()
            ZStack {
                HStack {
                    if let p = session.previousChannel { zapButton(p, forward: false) }
                    Spacer()
                    if let n = session.nextChannel { zapButton(n, forward: true) }
                }
                HStack(spacing: 56) {
                    RingButton(icon: "gobackward.10") { session.shift(by: -10); chrome.poke() }.opacity(session.canRewind ? 1 : 0.3)
                    RingButton(icon: engine.playing ? "pause.fill" : "play.fill", size: 84) { engine.toggle(); chrome.poke() }
                    RingButton(icon: "goforward.10") { session.shift(by: 10); chrome.poke() }.opacity(session.canRewind && !session.atLive ? 1 : 0.3)
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button { session.goLive(); chrome.poke() } label: {
                    LiveBadge(on: session.atLive)
                        .padding(.horizontal, 14).frame(height: 36)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .accessibilityLabel(session.atLive ? "Live" : "Zurück zu Live")
            }
            if session.canRewind {
                let span = max(session.span, 1)
                Scrubber(value: 1 - (scrubBehind ?? session.behind) / span,
                         onScrub: { f in scrubBehind = (1 - f) * span; chrome.hold = true; chrome.poke() },
                         onCommit: { f in session.seek(behind: (1 - f) * span); scrubBehind = nil; chrome.hold = false; chrome.poke() })
                HStack {
                    Text(Date().addingTimeInterval(-span).formatted(date: .omitted, time: .shortened))
                    Spacer()
                    if (scrubBehind ?? session.behind) >= 8 { Text("−" + clock(scrubBehind ?? session.behind)).foregroundStyle(Theme.accent) }
                    Spacer()
                    Text(Date().formatted(date: .omitted, time: .shortened))
                }
                .font(.system(size: 17, weight: .medium, design: .monospaced))
            }
            HStack(spacing: 18) {
                ChannelLogo(channel: session.current, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.now?.title ?? session.current.name).font(Theme.heading(22)).lineLimit(1)
                    if let n = session.now { Text(n.times).foregroundStyle(Theme.muted) }
                }
                Spacer()
                Button { open(.channels) } label: { Label("Sender", systemImage: "list.bullet") }
                    .buttonStyle(.glass)
                Button { open(.epg) } label: { Label("EPG", systemImage: "calendar") }
                    .buttonStyle(.glass)
                if engine.pipPossible {
                    Button { engine.togglePictureInPicture() } label: { Image(systemName: "pip.enter").font(.system(size: 17, weight: .medium)) }
                        .buttonStyle(GlassCircle(size: 44))
                        .accessibilityLabel("Bild-in-Bild")
                }
            }
            .font(.system(size: 18, weight: .medium))
            .labelStyle(PlayerRowLabel(iconOnly: horizontal == .compact && vertical == .regular))
            .padding(.top, 8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.15), .black.opacity(0.15), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false))
    }

    private func zapButton(_ c: LiveChannel, forward: Bool) -> some View {
        Button { session.zap(forward ? 1 : -1); chrome.poke() } label: {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    if !forward { Image(systemName: "chevron.left") }
                    ChannelLogo(channel: c, size: 46)
                    if forward { Image(systemName: "chevron.right") }
                }
                Text(c.name).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: 110)
            }
            .padding(10)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private func open(_ p: LivePlayerScreen.Panel) {
        chrome.hold = true
        withAnimation(.easeInOut(duration: 0.25)) { panel = p }
    }
}
