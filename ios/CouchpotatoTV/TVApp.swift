import SwiftUI

/// Couchpotato on Apple TV – built like the Fire TV app (top bar, rows on Start, Live TV with channel list
/// and preview, the same player panels). The core – provider, household, programme, progress – is the
/// iPhone's code, shared through the project.
@main
struct CouchpotatoTVApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TVRoot()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, p in
                    if p == .active { Task { await model.becameActive() } }
                    if p == .background { model.data.flush(); Task { await model.syncNow(quiet: true) } }
                }
                .onAppear {
                    ImageStore.shared.providerHost = model.login?.host
                    #if DEBUG
                    if TVScreenshots.screen != nil { TVScreenshots.install(model) }
                    #endif
                }
                .onChange(of: model.login) { _, l in ImageStore.shared.providerHost = l?.host }
                .task(id: phase) {
                    // like on the iPhone: the household every 2 minutes while the app is open
                    guard phase == .active else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(120))
                        guard !Task.isCancelled, model.vod == nil, !model.liveFullscreen else { continue }
                        await model.syncNow(quiet: true)
                    }
                }
        }
    }
}

struct TVRoot: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var reminders = TVReminderWatch()

    var body: some View {
        ZStack {
            Group {
                if model.ready { TVShell() } else { TVWelcome() }
            }
            if let r = reminders.note, model.vod == nil, !model.liveFullscreen { TVReminderNote(reminder: r) { reminders.note = nil } }
        }
        .background(Theme.background.ignoresSafeArea())
        .task {
            // reminders every 20 s (like the Fire TV); the own guide once a day when no TV hands one over
            while !Task.isCancelled {
                reminders.tick(model)
                if model.ready && model.orderedTVs.isEmpty { await TVGuideLoader.refreshIfDue(model) }
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .fullScreenCover(isPresented: Binding(get: { model.vod != nil }, set: { if !$0 { model.closeVod() } })) {
            if let vod = model.vod { TVVodPlayer(session: vod) }
        }
        .fullScreenCover(isPresented: Binding(get: { model.liveFullscreen && model.live != nil }, set: { if !$0 { model.stopLive() } })) {
            if let live = model.live { TVLivePlayer(session: live) }
        }
        .sheet(item: $model.pinRequest) { TVPinSheet(request: $0) }
        .fullScreenCover(isPresented: Binding(get: { model.lockedReason != nil }, set: { if !$0 { model.lockedReason = nil } })) {
            TVLocked(reason: model.lockedReason ?? "")
        }
        .alert("Hinweis", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
        .alert("IPTV-Zugang übernehmen?", isPresented: Binding(get: { model.pendingIptv != nil }, set: { if !$0 { model.pendingIptv = nil } })) {
            Button("Übernehmen") {
                let login = model.pendingIptv
                model.pendingIptv = nil
                Task { _ = await model.setLogin(login) }
            }
            Button("Nicht jetzt", role: .cancel) {}
        } message: {
            Text("Dein Hauptfernseher teilt seinen IPTV-Zugang mit dem Haushalt. Soll das Apple TV ihn auch nutzen?")
        }
    }
}
