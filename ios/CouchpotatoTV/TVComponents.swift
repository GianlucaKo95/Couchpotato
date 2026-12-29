import SwiftUI

/// Sizes of the Fire TV app, scaled to Apple TV's 1920 × 1080 points.
enum TV {
    static let pad: CGFloat = 80          // ScreenPadding
    static let gap: CGFloat = 28          // RowGap
    static let poster = CGSize(width: 210, height: 315)
    static let wide = CGSize(width: 384, height: 216)     // Weiterschauen, Sender
    static let channel = CGSize(width: 300, height: 169)
    static let radius: CGFloat = 14
}

/// No system lift: our own focus look – a gold frame and a slight zoom, like on Fire TV.
struct TVPlain: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Gives its content whether the surrounding button has the focus.
struct Focused<Content: View>: View {
    @Environment(\.isFocused) private var focused
    var onFocus: (() -> Void)? = nil
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(focused)
            .onChange(of: focused) { _, f in if f { onFocus?() } }
    }
}

extension View {
    /// The focus frame of the tiles. `zoom: false` when the whole tile (picture + title) zooms with
    /// `tvLift`, so the frame never covers the title under it.
    func tvFocusFrame(_ focused: Bool, radius: CGFloat = TV.radius, zoom: Bool = true) -> some View {
        self
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(focused ? Theme.accent : .clear, lineWidth: 5))
            .scaleEffect(zoom && focused ? 1.06 : 1)
            .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 18, y: 8)
            .animation(.easeOut(duration: 0.15), value: focused)
    }

    /// Zooms a whole tile (picture and the title below it) and draws it above its neighbours.
    func tvLift(_ focused: Bool) -> some View {
        self
            .scaleEffect(focused ? 1.06 : 1, anchor: .top)
            .zIndex(focused ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Pill tab / chip (top bar, seasons, filters).
struct TVPill: View {
    let label: String
    var selected = false
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused { f in
                HStack(spacing: 10) {
                    if let icon { Image(systemName: icon) }
                    Text(label)
                }
                .font(.system(size: 26, weight: .semibold))
                .padding(.horizontal, 28).padding(.vertical, 14)
                .foregroundStyle(f ? Theme.onAccent : selected ? Theme.background : Theme.text)
                .background(f ? Theme.accent : selected ? Theme.text : Color.white.opacity(0.06), in: Capsule())
                .scaleEffect(f ? 1.05 : 1)
                .animation(.easeOut(duration: 0.12), value: f)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// Round icon button of the top bar (search, settings).
struct TVRoundIcon: View {
    let icon: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused { f in
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 64, height: 64)
                    .foregroundStyle(f ? Theme.onAccent : selected ? Theme.background : Theme.text)
                    .background(f ? Theme.accent : selected ? Theme.text : Color.white.opacity(0.06), in: Circle())
                    .scaleEffect(f ? 1.08 : 1)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// The big action buttons on the detail pages and in the player panels.
struct TVActionButton: View {
    let label: String
    var icon: String? = nil
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused { f in
                HStack(spacing: 12) {
                    if let icon { Image(systemName: icon) }
                    Text(label)
                }
                .font(.system(size: 28, weight: .semibold))
                .padding(.horizontal, 36).frame(minHeight: 72)
                .foregroundStyle(f ? Theme.onAccent : primary ? Theme.background : Theme.text)
                .background(f ? Theme.accent : primary ? Theme.text : Color.white.opacity(0.1), in: Capsule())
                .scaleEffect(f ? 1.05 : 1)
                .animation(.easeOut(duration: 0.12), value: f)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// A titled horizontal row ("Shelf" on Fire TV).
struct TVShelf<Content: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 32, weight: .medium)).foregroundStyle(Theme.text).padding(.leading, TV.pad)
            if let hint { Text(hint).font(.system(size: 22)).foregroundStyle(Theme.faint).padding(.leading, TV.pad) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: TV.gap) { content() }
                    .padding(.horizontal, TV.pad).padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// Portrait cover of a film or series.
struct TVPosterTile: View {
    let entry: Entry
    var onFocus: ((Entry) -> Void)? = nil

    var body: some View {
        NavigationLink(value: entry) {
            Focused(onFocus: { onFocus?(entry) }) { f in
                VStack(alignment: .leading, spacing: 10) {
                    RemoteImage(url: entry.image) {
                        Theme.surface.overlay(Text(entry.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(12))
                    }
                    .frame(width: TV.poster.width, height: TV.poster.height)
                    .tvFocusFrame(f, zoom: false)
                    Text(entry.name).font(.system(size: 22, weight: f ? .semibold : .regular))
                        .foregroundStyle(f ? Theme.text : Theme.muted).lineLimit(1).frame(width: TV.poster.width, alignment: .leading)
                }
                .tvLift(f)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// Progress line at the bottom of a picture.
struct TVProgressLine: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(Theme.accent).frame(width: g.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

/// Weiterschauen tile (16:9 with progress).
struct TVContinueTile: View {
    let entry: ProgressEntry
    var onFocus: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused(onFocus: onFocus) { f in
                VStack(alignment: .leading, spacing: 10) {
                    RemoteImage(url: entry.item.image) { Theme.surface }
                        .frame(width: TV.wide.width, height: TV.wide.height)
                        .overlay(alignment: .bottom) { TVProgressLine(fraction: entry.upNext ? 0 : entry.fraction) }
                        .overlay(alignment: .topLeading) {
                            if entry.upNext {
                                Text("Neue Folge").font(.system(size: 18, weight: .bold)).padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Theme.accent, in: Capsule()).foregroundStyle(Theme.onAccent).padding(10)
                            }
                        }
                        .tvFocusFrame(f, zoom: false)
                    Text(entry.item.title).font(.system(size: 22, weight: f ? .semibold : .regular))
                        .foregroundStyle(f ? Theme.text : Theme.muted).lineLimit(1).frame(width: TV.wide.width, alignment: .leading)
                    if let s = entry.item.subtitle {
                        Text(s).font(.system(size: 19)).foregroundStyle(Theme.faint).lineLimit(1).frame(width: TV.wide.width, alignment: .leading)
                    }
                }
                .tvLift(f)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// A channel: logo on a tile, name and what runs now.
struct TVChannelTile: View {
    let channel: LiveChannel
    var now: String? = nil
    var onFocus: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused(onFocus: onFocus) { f in
                VStack(alignment: .leading, spacing: 10) {
                    ZStack {
                        Theme.surface
                        RemoteImage(url: channel.logo, mode: .fit) {
                            Text(channel.name).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(14)
                        }
                        .padding(28)
                    }
                    .frame(width: TV.channel.width, height: TV.channel.height)
                    .tvFocusFrame(f, zoom: false)
                    Text(channel.name).font(.system(size: 22, weight: f ? .semibold : .regular))
                        .foregroundStyle(f ? Theme.text : Theme.muted).lineLimit(1).frame(width: TV.channel.width, alignment: .leading)
                    if let now { Text(now).font(.system(size: 19)).foregroundStyle(Theme.faint).lineLimit(1).frame(width: TV.channel.width, alignment: .leading) }
                }
                .tvLift(f)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// Big picture in the top right, fading into the background to the left and bottom (Fire TV "WideBackdrop").
struct TVBackdrop: View {
    let url: String?
    var large = true

    var body: some View {
        GeometryReader { g in
            if let url {
                RemoteImage(url: url) { Color.clear }
                    .frame(width: g.size.width * (large ? 0.66 : 0.5), height: g.size.height * (large ? 0.74 : 0.62))
                    .clipped()
                    .overlay(LinearGradient(stops: [.init(color: Theme.background, location: 0), .init(color: Theme.background.opacity(0.78), location: 0.22),
                                                    .init(color: Theme.background.opacity(0.2), location: 0.5), .init(color: .clear, location: 1)],
                                            startPoint: .leading, endPoint: .trailing))
                    .overlay(LinearGradient(stops: [.init(color: Theme.background.opacity(0.55), location: 0), .init(color: .clear, location: 0.18),
                                                    .init(color: .clear, location: 0.52), .init(color: Theme.background, location: 1)],
                                            startPoint: .top, endPoint: .bottom))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .id(url)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: url)
        .allowsHitTesting(false)
    }
}

/// Clock in the top bar.
struct TVClock: View {
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            Text(ctx.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 28, weight: .medium)).foregroundStyle(Theme.muted)
        }
    }
}

/// A dark panel at the side of the screen (player panels, menus).
struct TVPanel<Content: View>: View {
    var width: CGFloat = 640
    var edge: Alignment = .leading
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.vertical, 50)
            .background(Theme.panel.opacity(0.96))
            .frame(maxWidth: .infinity, alignment: edge)
            .ignoresSafeArea()
    }
}

/// A row in a panel list (channels, tracks, settings).
struct TVListRow<Leading: View>: View {
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var checked = false
    @ViewBuilder var leading: () -> Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Focused { f in
                HStack(spacing: 18) {
                    leading()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 26, weight: .semibold)).lineLimit(1)
                        if let subtitle { Text(subtitle).font(.system(size: 21)).lineLimit(1).opacity(0.75) }
                    }
                    Spacer(minLength: 12)
                    if let value { Text(value).font(.system(size: 24)).opacity(0.8) }
                    if checked { Image(systemName: "checkmark").font(.system(size: 24, weight: .bold)) }
                }
                .foregroundStyle(f ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 24).padding(.vertical, 14)
                .background(f ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .buttonStyle(TVPlain())
    }
}

extension TVListRow where Leading == EmptyView {
    init(title: String, subtitle: String? = nil, value: String? = nil, checked: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, value: value, checked: checked, leading: { EmptyView() }, action: action)
    }
}

func tvClock(_ seconds: Double) -> String {
    let s = max(Int(seconds), 0)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
