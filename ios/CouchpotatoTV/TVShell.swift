import SwiftUI

enum TVTab: Hashable { case start, live, movies, series, search, settings }

/// Pages pushed over the tabs (besides film/series pages).
enum TVRoute: Hashable { case guide, profiles }

/// Top bar like on Fire TV: logo, Start · Live-TV · Filme · Serien, profile, search, settings, clock.
struct TVShell: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: TVTab = .start
    @State private var path = NavigationPath()
    @FocusState private var barFocus: TVTab?

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 0) {
                TVTopBar(tab: $tab, barFocus: $barFocus)
                Group {
                    switch tab {
                    case .start: if model.profile.kid { TVKidsHome() } else { TVHome() }
                    case .live: TVLive()
                    case .movies: TVBrowse(kind: Entry.movie)
                    case .series: TVBrowse(kind: Entry.series)
                    case .search: TVSearch()
                    case .settings: TVSettings()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationDestination(for: Entry.self) { TVDetail(entry: $0) }
            .navigationDestination(for: TVRoute.self) { r in
                switch r {
                case .guide: TVGuide()
                case .profiles: TVProfileList()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        // a shortcut up: Menu first jumps into the top bar (on the active tab), then from another tab
        // to Start; only on Start in the bar it leaves the app (the system handles it then)
        .onExitCommand(perform: path.isEmpty && !(barFocus != nil && tab == .start) ? {
            if barFocus == nil { barFocus = tab }
            else { tab = .start; barFocus = .start }
        } : nil)
        .task { await model.refreshCatalog(force: false, background: true) }
        .onAppear {
            #if DEBUG
            switch TVScreenshots.screen {
            case "live": tab = .live
            case "movies": tab = .movies
            case "series": tab = .series
            case "settings": tab = .settings
            case "guide": tab = .live; path.append(TVRoute.guide)
            case "detail": if let e = model.newest(Entry.movie).first { path.append(e) }
            case "profiles": path.append(TVRoute.profiles)
            default: break
            }
            #endif
        }
    }
}

struct TVTopBar: View {
    @EnvironmentObject private var model: AppModel
    @Binding var tab: TVTab
    var barFocus: FocusState<TVTab?>.Binding

    var body: some View {
        HStack(spacing: 18) {
            Image("Logo").resizable().scaledToFit().frame(height: 56)
            Spacer().frame(width: 18)
            TVPill(label: "Start", selected: tab == .start) { tab = .start }.focused(barFocus, equals: .start)
            TVPill(label: "Live-TV", selected: tab == .live) { tab = .live }.focused(barFocus, equals: .live)
            TVPill(label: "Filme", selected: tab == .movies) { tab = .movies }.focused(barFocus, equals: .movies)
            TVPill(label: "Serien", selected: tab == .series) { tab = .series }.focused(barFocus, equals: .series)
            if model.loadingCatalog {
                Text("Lädt …").font(.system(size: 22)).foregroundStyle(Theme.faint)
            }
            Spacer()
            Button { model.showProfiles = true } label: {
                Focused { f in
                    Avatar(profile: model.profile, size: 64)
                        .overlay(Circle().stroke(f ? Theme.accent : .clear, lineWidth: 4))
                        .scaleEffect(f ? 1.08 : 1)
                }
            }
            .buttonStyle(TVPlain())
            TVRoundIcon(icon: "magnifyingglass", selected: tab == .search) { tab = .search }.focused(barFocus, equals: .search)
            TVRoundIcon(icon: "gearshape", selected: tab == .settings) {
                // in a kids profile only with the parents' PIN
                if model.profile.kid && ParentPin.isSet {
                    model.pinRequest = PinRequest(title: "Eltern-PIN für die Einstellungen", setNew: false) { tab = .settings }
                } else { tab = .settings }
            }
            .focused(barFocus, equals: .settings)
            TVClock().padding(.leading, 12)
        }
        .padding(.horizontal, TV.pad).padding(.top, 40).padding(.bottom, 10)
        .focusSection()
        .sheet(isPresented: $model.showProfiles) { TVProfiles() }
    }
}

/// "Wer schaut?" – the household's profiles.
struct TVProfiles: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 50) {
            Text("Wer schaut?").font(.system(size: 52, weight: .bold)).foregroundStyle(Theme.text)
            HStack(spacing: 50) {
                ForEach(model.profiles, id: \.id) { p in
                    Button {
                        dismiss()
                        model.chooseProfile(p.id)
                    } label: {
                        Focused { f in
                            VStack(spacing: 16) {
                                Avatar(profile: p, size: 180, rounded: true)
                                    .overlay(RoundedRectangle(cornerRadius: 180 * 0.24).stroke(f ? Theme.accent : p.id == model.profile.id ? Theme.text.opacity(0.5) : .clear, lineWidth: 6))
                                    .scaleEffect(f ? 1.08 : 1)
                                Text(p.name).font(.system(size: 28, weight: f ? .semibold : .regular)).foregroundStyle(f ? Theme.text : Theme.muted)
                                if p.kid { Text("Kinder").font(.system(size: 20)).foregroundStyle(Theme.faint) }
                            }
                        }
                    }
                    .buttonStyle(TVPlain())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }
}
