import SwiftUI
import UIKit
import WidgetKit

/// Roadmap AP-4.7 – "Weiterschauen" on the Home Screen: small = the latest title, medium = three.
struct ContinueEntry: TimelineEntry {
    let date: Date
    let items: [ContinueShareItem]
    let images: [String: UIImage]
}

struct ContinueProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueEntry {
        ContinueEntry(date: .now, items: [ContinueShareItem(key: "", title: "Ein Film", subtitle: nil, image: nil, fraction: 0.4)], images: [:])
    }

    func getSnapshot(in context: Context, completion: @escaping (ContinueEntry) -> Void) {
        Task { completion(await load(count: context.family == .systemSmall ? 1 : 3)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueEntry>) -> Void) {
        Task {
            let e = await load(count: context.family == .systemSmall ? 1 : 3)
            completion(Timeline(entries: [e], policy: .after(.now.addingTimeInterval(3600))))
        }
    }

    private func load(count: Int) async -> ContinueEntry {
        let items = Array(ContinueShare.read().prefix(count))
        var images: [String: UIImage] = [:]
        for i in items {
            guard let s = i.image, let url = URL(string: s),
                  let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data) else { continue }
            images[i.key] = img.preparingThumbnail(of: CGSize(width: 300, height: 450)) ?? img
        }
        return ContinueEntry(date: .now, items: items, images: images)
    }
}

struct ContinueWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ContinueEntry

    var body: some View {
        Group {
            if entry.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "play.rectangle").font(.title2)
                    Text("Nichts zum Weiterschauen").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
            } else if family == .systemSmall, let i = entry.items.first {
                tile(i).widgetURL(link(i))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Weiterschauen").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ForEach(entry.items, id: \.key) { i in Link(destination: link(i)) { tile(i) } }
                    }
                }
            }
        }
        .containerBackground(Color(red: 0.07, green: 0.07, blue: 0.08), for: .widget)
    }

    private func link(_ i: ContinueShareItem) -> URL {
        URL(string: "couchpotato://continue/" + (i.key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))!
    }

    private func tile(_ i: ContinueShareItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottom) {
                if let img = entry.images[i.key] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.08).overlay(Text(i.title).font(.caption2).padding(4))
                }
                GeometryReader { g in
                    Rectangle().fill(Color(red: 0.96, green: 0.62, blue: 0.22)).frame(width: g.size.width * i.fraction, height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(i.title).font(.caption2.weight(.semibold)).lineLimit(1).foregroundStyle(.white)
            if family == .systemSmall, let s = i.subtitle { Text(s).font(.caption2).lineLimit(1).foregroundStyle(.secondary) }
        }
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "continue", provider: ContinueProvider()) { ContinueWidgetView(entry: $0) }
            .configurationDisplayName("Weiterschauen")
            .description("Wo du in Filmen und Serien stehen geblieben bist.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct CouchpotatoWidgets: WidgetBundle {
    var body: some Widget { ContinueWidget() }
}
