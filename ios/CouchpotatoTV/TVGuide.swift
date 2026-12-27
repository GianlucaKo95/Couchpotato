import SwiftUI

/// TV-Guide like on Fire TV: channels down the left, a time line across, the shows as blocks.
/// ◀▶ through the shows of a row (the window moves along), ▲▼ through the channels; OK on a running
/// show switches to it, on a later one sets / removes a reminder. Filters: favourites, lists, all.
struct TVGuide: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var guide = GuideStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var filter = "fav"
    @State private var start = TVGuide.slot(Date())
    @State private var focusedShow: GuideStore.Show?
    @State private var focusedChannel: LiveChannel?

    private static let span: TimeInterval = 3 * 3600          // visible window
    private static let width: CGFloat = 1300                   // points for the window
    private static func slot(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 1800).rounded(.down) * 1800) }

    private var channels: [LiveChannel] {
        let base: [LiveChannel]
        switch filter {
        case "fav": base = model.favorites.isEmpty ? model.recent : model.favorites
        case "all": base = model.allChannels
        default: base = model.channelList(String(filter.dropFirst(5)))?.channels ?? []
        }
        return base.filter { guide.has($0.id) }.prefix(filter == "all" ? 300 : 200).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            timeline
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(channels) { c in row(c) }
                }
                .padding(.bottom, 60)
            }
            .scrollClipDisabled()
            if channels.isEmpty {
                Text(guide.loadedAt == nil ? (guide.loading ? "Programm wird geladen …" : "Noch kein Programm – es kommt vom Fernseher im WLAN oder wird einmal am Tag geladen.")
                     : "Für diese Sender gibt es kein Programm.")
                    .font(.system(size: 28)).foregroundStyle(Theme.muted).padding(.horizontal, TV.pad)
            }
        }
        .padding(.top, 50)
        .background(Theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await guide.refresh(from: model.orderedTVs.first); await TVGuideLoader.refreshIfDue(model) }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Text("TV-Guide").font(.system(size: 48, weight: .bold)).foregroundStyle(Theme.text)
            Spacer().frame(width: 20)
            TVPill(label: "Favoriten", selected: filter == "fav") { filter = "fav" }
            ForEach(model.channelLists, id: \.name) { l in TVPill(label: "☆ " + l.name, selected: filter == "list:" + l.name) { filter = "list:" + l.name } }
            TVPill(label: "Alle", selected: filter == "all") { filter = "all" }
            Spacer()
            TVPill(label: "Jetzt", icon: "clock") { start = Self.slot(Date()) }
        }
        .padding(.horizontal, TV.pad)
        .focusSection()
    }

    private var timeline: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(start.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.muted)
                if let s = focusedShow, let c = focusedChannel {
                    Text("\(c.name) · \(s.start.formatted(date: .omitted, time: .shortened))–\(s.stop.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 20)).foregroundStyle(Theme.faint).lineLimit(1)
                }
            }
            .frame(width: 300, alignment: .leading)
            ZStack(alignment: .leading) {
                ForEach(0..<6, id: \.self) { i in
                    let t = start.addingTimeInterval(Double(i) * 1800)
                    Text(t.formatted(date: .omitted, time: .shortened)).font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.muted)
                        .offset(x: Self.width * CGFloat(Double(i) * 1800 / Self.span))
                }
                let nowX = Self.width * CGFloat(Date().timeIntervalSince(start) / Self.span)
                if nowX >= 0 && nowX <= Self.width { Rectangle().fill(Theme.accent).frame(width: 3, height: 30).offset(x: nowX) }
            }
            .frame(width: Self.width, alignment: .leading)
        }
        .padding(.horizontal, TV.pad)
    }

    private func row(_ c: LiveChannel) -> some View {
        let end = start.addingTimeInterval(Self.span)
        let shows = guide.shows(for: c.id).filter { $0.stop > start && $0.start < end }
        return HStack(spacing: 0) {
            HStack(spacing: 14) {
                ChannelLogo(channel: c, size: 52)
                Text(c.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            }
            .frame(width: 300, alignment: .leading)
            ZStack(alignment: .leading) {
                Color.white.opacity(0.03)
                ForEach(shows, id: \.self) { s in block(s, c, end: end) }
            }
            .frame(width: Self.width, height: 76, alignment: .leading)
            .clipped()
        }
        .padding(.horizontal, TV.pad)
        .focusSection()
    }

    private func block(_ s: GuideStore.Show, _ c: LiveChannel, end: Date) -> some View {
        let from = max(s.start, start), to = min(s.stop, end)
        let x = Self.width * CGFloat(from.timeIntervalSince(start) / Self.span)
        let w = max(Self.width * CGFloat(to.timeIntervalSince(from) / Self.span) - 4, 24)
        let running = s.start <= Date() && s.stop > Date()
        let reminded = model.hasReminder(c.id, s.start)
        return Button {
            if running { model.startLive(channels, at: c, category: "TV-Guide", fullscreen: true) }
            else if s.start > Date() { model.toggleReminder(c, s.start, s.stop, s.title) }
        } label: {
            Focused(onFocus: {
                focusedShow = s; focusedChannel = c
                // reaching the edge moves the window along
                if s.stop > end.addingTimeInterval(-600) { start = Self.slot(s.start) }
                else if s.start < start { start = Self.slot(max(s.start, Date().addingTimeInterval(-6 * 3600))) }
            }) { f in
                HStack(spacing: 6) {
                    if reminded { Image(systemName: "bell.fill").font(.system(size: 16)) }
                    Text(s.title).font(.system(size: 20, weight: running ? .semibold : .regular)).lineLimit(2)
                }
                .padding(.horizontal, 12)
                .frame(width: w, height: 72, alignment: .leading)
                .foregroundStyle(f ? Theme.onAccent : Theme.text)
                .background(f ? Theme.accent : running ? Theme.surface.opacity(1) : Theme.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .buttonStyle(TVPlain())
        .padding(.leading, x)                 // padding, not offset: the focus engine goes by the layout
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
