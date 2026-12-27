import SwiftUI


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
