import SwiftUI

/// Live TV like on Fire TV: categories on the left, the channel list in the middle, a preview on the right
/// that starts by itself after a second on a channel (not in kids profiles). OK = full screen.
struct TVLive: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var guide = GuideStore.shared
    @StateObject private var preview = PlayerEngine()
    @State private var category = "fav"
    @State private var focusedChannel: LiveChannel?
    @State private var playing: Int64?
    @State private var newListFor: LiveChannel?
    @State private var renameFor: LiveChannel?
    @State private var text = ""
    @FocusState private var focusedGroup: String?
    @State private var inChannels = false
    @FocusState private var channelFocus: Int64?

    private struct Group_: Identifiable { let id: String; let name: String }

    private var groups: [Group_] {
        var g = [Group_(id: "fav", name: "★ Favoriten"), Group_(id: "recent", name: "Zuletzt gesehen")]
        g += model.channelLists.map { Group_(id: "list:" + $0.name, name: "☆ " + $0.name) }
        g += model.categories(Entry.live).map { Group_(id: "cat:" + $0.id, name: $0.name) }
        return g
    }

    private var groupName: String { groups.first { $0.id == category }?.name ?? "Live-TV" }

    private var channels: [LiveChannel] {
        switch category {
        case "fav": return model.favorites
        case "recent": return model.recent
        default:
            if category.hasPrefix("list:") { return model.channelList(String(category.dropFirst(5)))?.channels ?? [] }
            let id = String(category.dropFirst(4))
            guard let c = model.categories(Entry.live).first(where: { $0.id == id }) else { return [] }
            return model.channels(in: c)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 30) {
            categoryColumn.frame(width: 380)
            channelColumn.frame(width: 640)
            previewColumn
        }
        .padding(.horizontal, TV.pad).padding(.top, 20)
        // switching to Live-TV in the top bar: straight into the groups
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            focusedGroup = category
        }
        // Menu in the channel list: back to the group first
        .onExitCommand(perform: inChannels ? { inChannels = false; focusedGroup = category } : nil)
        .onDisappear { preview.stop(); playing = nil }
        .onChange(of: model.liveFullscreen) { _, full in if full { preview.stop(); playing = nil } }
        .task { await guide.refresh(from: model.orderedTVs.first) }
        .task(id: focusedChannel?.id) {
            // AP: preview after a second on a channel – never in a kids profile, never while full screen runs
            guard let c = focusedChannel, !model.profile.kid, !model.liveFullscreen else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, playing != c.id, let url = model.client?.liveURL(c.id) else { return }
            playing = c.id
            preview.open(url)
            preview.setMuted(false)
        }
        .sheet(item: $newListFor) { c in
            TVTextSheet(title: "Neue Senderliste", prompt: "Name, z. B. Sport", text: $text, action: "Anlegen") {
                let n = text.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { model.toggleChannelList(n, c) }
            }
        }
        .sheet(item: $renameFor) { c in
            TVTextSheet(title: "Sender umbenennen", prompt: "Leer = Name vom Anbieter", text: $text, action: "Speichern") {
                model.renameChannel(c.id, text)
            }
        }
        .onAppear { if model.favorites.isEmpty && !model.recent.isEmpty { category = "recent" } else if model.favorites.isEmpty, let first = groups.dropFirst(2).first { category = first.id } }
    }

    private var categoryColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 4) {
                NavigationLink(value: TVRoute.guide) {
                    Focused { f in
                        Label("TV-Guide", systemImage: "list.bullet.rectangle").font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(f ? Theme.onAccent : Theme.text)
                            .padding(.horizontal, 22).padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(f ? Theme.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .buttonStyle(TVPlain())
                .padding(.bottom, 10)
                ForEach(groups) { g in
                    Button { category = g.id } label: {
                        Focused(onFocus: { groupFocused(g.id) }) { f in
                            Text(g.name).font(.system(size: 26, weight: category == g.id ? .semibold : .regular)).lineLimit(1)
                                .foregroundStyle(f ? Theme.onAccent : category == g.id ? Theme.text : Theme.muted)
                                .padding(.horizontal, 22).padding(.vertical, 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(f ? Theme.accent : category == g.id ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .buttonStyle(TVPlain())
                    .focused($focusedGroup, equals: g.id)
                }
            }
            .padding(.vertical, 10)
        }
        .focusSection()
    }

    /// Back from the channel list, focus goes to the group being looked at.
    private func groupFocused(_ id: String) {
        if inChannels && id != category {
            inChannels = false
            focusedGroup = category
            return
        }
        inChannels = false
        category = id
    }

    private var channelColumn: some View {
        let list = channels
        return ScrollViewReader { proxy in ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 4) {
                Color.clear.frame(height: 0).id("top")
                if list.isEmpty {
                    Text(category == "fav" ? "Noch keine Favoriten – lange drücken auf einem Sender legt ihn an." : "Keine Sender in dieser Gruppe.")
                        .font(.system(size: 24)).foregroundStyle(Theme.muted).padding(20)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                    Button {
                        preview.stop(); playing = nil
                        model.startLive(list, at: c, category: groupName, fullscreen: true)
                    } label: {
                        Focused(onFocus: {
                            focusedChannel = c
                            // from the groups into the channels: always the first channel, from the top
                            let coming = !inChannels
                            inChannels = true
                            if coming, let first = list.first, first.id != c.id {
                                proxy.scrollTo("top", anchor: .top)
                                Task { try? await Task.sleep(for: .milliseconds(60)); channelFocus = first.id }
                            }
                        }) { f in
                            HStack(spacing: 18) {
                                Text("\(i + 1)").font(.system(size: 22, weight: .medium).monospacedDigit()).frame(width: 52, alignment: .trailing).opacity(0.6)
                                ChannelLogo(channel: c, size: 64)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(c.name).font(.system(size: 25, weight: .semibold)).lineLimit(1)
                                    if let now = nowShow(c) { Text(now.title).font(.system(size: 20)).lineLimit(1).opacity(0.75) }
                                }
                                Spacer(minLength: 8)
                                if model.isFavorite(c) { Image(systemName: "star.fill").font(.system(size: 20)).opacity(0.8) }
                                if playing == c.id { Image(systemName: "speaker.wave.2.fill").font(.system(size: 20)) }
                            }
                            .foregroundStyle(f ? Theme.onAccent : Theme.text)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(f ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .buttonStyle(TVPlain())
                    .focused($channelFocus, equals: c.id)
                    .contextMenu {
                        Button(model.isFavorite(c) ? "Aus Favoriten entfernen" : "Zu Favoriten") { model.toggleFavorite(c) }
                        ForEach(model.channelLists, id: \.name) { l in
                            let on = l.channels.contains { $0.id == c.id }
                            Button((on ? "Aus „" : "Zu „") + l.name + "“") { model.toggleChannelList(l.name, c) }
                        }
                        Button("Neue Liste …") { text = ""; newListFor = c }
                        Button("Umbenennen …") { text = c.name; renameFor = c }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .focusSection()
        }
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack {
                Color.black
                if model.profile.kid {
                    Image(systemName: "tv").font(.system(size: 60)).foregroundStyle(Theme.faint)
                } else {
                    PlayerSurface(engine: preview, refresh: model.liveFullscreen)
                    if playing != nil && preview.buffering { ProgressView() }
                    if playing == nil { Text("Vorschau startet auf einem Sender").font(.system(size: 22)).foregroundStyle(Theme.faint) }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: TV.radius))
            if let c = focusedChannel {
                Text(c.name).font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                let shows = guide.shows(for: c.id).filter { $0.stop > Date() }
                if let now = shows.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(now.start.formatted(date: .omitted, time: .shortened)) – \(now.stop.formatted(date: .omitted, time: .shortened))  \(now.title)")
                            .font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                        TVProgressLine(fraction: Date().timeIntervalSince(now.start) / max(now.stop.timeIntervalSince(now.start), 1)).frame(width: 300).clipShape(Capsule())
                    }
                    ForEach(shows.dropFirst().prefix(3), id: \.self) { s in
                        Text("\(s.start.formatted(date: .omitted, time: .shortened))  \(s.title)").font(.system(size: 22)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                } else {
                    Text("Kein Programm für diesen Sender").font(.system(size: 22)).foregroundStyle(Theme.faint)
                }
                Text("OK: Vollbild · lange drücken: Favorit, Listen").font(.system(size: 20)).foregroundStyle(Theme.faint).padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nowShow(_ c: LiveChannel) -> GuideStore.Show? {
        guide.shows(for: c.id).first { $0.start <= Date() && $0.stop > Date() }
    }
}
