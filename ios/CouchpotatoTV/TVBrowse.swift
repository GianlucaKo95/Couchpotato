import SwiftUI

/// Filme / Serien like on Fire TV: categories on the left, the covers of the chosen one on the right.
struct TVBrowse: View {
    @EnvironmentObject private var model: AppModel
    let kind: Character
    @State private var category: String?
    @FocusState private var focusedCat: String?
    @State private var inGrid = false
    @FocusState private var gridFocus: String?

    private let columns = [GridItem(.adaptive(minimum: TV.poster.width, maximum: TV.poster.width), spacing: TV.gap, alignment: .top)]

    /// Coming back from the covers, focus goes to the category being looked at – not the one the
    /// focus engine happens to land on (usually the top one).
    private func catFocused(_ id: String, first: String?) {
        let current = category ?? first
        if inGrid, let current, id != current {
            inGrid = false
            focusedCat = current
            return
        }
        inGrid = false
        category = id
    }

    /// From the categories into the covers: always the first one, from the top.
    private func enterGrid(_ e: Entry, first: Entry?, _ proxy: ScrollViewProxy) {
        let coming = !inGrid
        inGrid = true
        guard coming, let first, e.id != first.id else { return }
        proxy.scrollTo("top", anchor: .top)
        Task { try? await Task.sleep(for: .milliseconds(60)); gridFocus = first.id }
    }

    var body: some View {
        let cats = model.categories(kind)
        HStack(alignment: .top, spacing: 30) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(cats) { c in
                        Button { category = c.id } label: {
                            Focused(onFocus: { catFocused(c.id, first: cats.first?.id) }) { f in
                                Text(c.name).font(.system(size: 26, weight: category == c.id ? .semibold : .regular)).lineLimit(1)
                                    .foregroundStyle(f ? Theme.onAccent : category == c.id ? Theme.text : Theme.muted)
                                    .padding(.horizontal, 22).padding(.vertical, 14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(f ? Theme.accent : category == c.id ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                        .buttonStyle(TVPlain())
                        .focused($focusedCat, equals: c.id)
                    }
                }
                .padding(.vertical, 10)
            }
            .frame(width: 380)
            .focusSection()

            ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                if let cat = cats.first(where: { $0.id == (category ?? cats.first?.id) }) {
                    let titles = model.titles(kind, in: cat)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(cat.name) · \(titles.count)").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.muted)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                            ForEach(titles) { e in
                                TVPosterTile(entry: e, onFocus: { _ in enterGrid(e, first: titles.first, proxy) })
                                    .focused($gridFocus, equals: e.id)
                            }
                        }
                    }
                    .id("top")
                    .padding(.vertical, 20).padding(.trailing, TV.pad)
                } else {
                    Text(model.loadingCatalog ? "Die Mediathek wird geladen …" : "Keine Kategorien")
                        .font(.system(size: 28)).foregroundStyle(Theme.muted).padding(40)
                }
            }
            .scrollClipDisabled()
            .focusSection()
            }
        }
        .padding(.leading, TV.pad).padding(.top, 20)
        // switching to this tab in the top bar: straight into the category list (like Fire TV)
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            focusedCat = category ?? model.categories(kind).first?.id
        }
        // Menu in the covers: back to the category first
        .onExitCommand(perform: inGrid ? { inGrid = false; focusedCat = category ?? model.categories(kind).first?.id } : nil)
    }
}
