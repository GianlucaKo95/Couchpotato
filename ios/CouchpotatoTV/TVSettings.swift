import SwiftUI

/// Einstellungen of the Apple TV: profile, household, IPTV access, playback, about.
struct TVSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var join = false
    @State private var login = false
    @State private var liveBuffer = Prefs.liveBuffer
    @State private var timeshift = Prefs.timeshiftMinutes
    @State private var loadEpg = Prefs.loadEpg

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 40) {
                section("Profil") {
                    TVListRow(title: model.profile.name, subtitle: model.profile.kid ? "Kinderprofil" : "Profil", value: "Wechseln",
                              leading: { Avatar(profile: model.profile, size: 56) }) { model.showProfiles = true }
                    NavigationLink(value: TVRoute.profiles) {
                        Focused { f in
                            HStack {
                                Text("Profile verwalten").font(.system(size: 26, weight: .semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .foregroundStyle(f ? Theme.onAccent : Theme.text)
                            .padding(.horizontal, 24).padding(.vertical, 14)
                            .background(f ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .buttonStyle(TVPlain())
                }
                section("Haushalt") { TVHouseholdRows(household: model.household, join: $join) }
                section("IPTV") {
                    TVListRow(title: "IPTV-Zugang", subtitle: model.login?.host ?? "nicht eingerichtet", value: model.login == nil ? "Eintragen" : "Ändern") { login = true }
                    TVListRow(title: "Mediathek aktualisieren", subtitle: model.loadingCatalog ? "lädt …" : "\(model.catalog.entries.count) Titel und Sender") {
                        Task { await model.refreshCatalog(force: true, background: false) }
                    }
                    TVListRow(title: "Programm (EPG)", subtitle: "Vom Fernseher im WLAN – ohne Fernseher lädt das Apple TV es einmal am Tag selbst", value: loadEpg ? "an" : "aus") {
                        loadEpg.toggle(); Prefs.loadEpg = loadEpg
                    }
                    TVListRow(title: "Programm jetzt laden", subtitle: GuideStore.shared.loadedAt.map { "Stand " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "noch keins") {
                        Task {
                            await GuideStore.shared.refresh(from: model.orderedTVs.first, force: true)
                            if model.orderedTVs.isEmpty || GuideStore.shared.error != nil { await TVGuideLoader.refreshIfDue(model, manual: true) }
                        }
                    }
                }
                section("Wiedergabe") {
                    TVListRow(title: "Live-Puffer", subtitle: "Mehr Puffer = seltener Stocken, das Bild startet etwas später", value: String(format: "%.1f s", Double(liveBuffer) / 1000)) {
                        let steps = [1000, 1500, 3000, 5000]
                        liveBuffer = steps[((steps.firstIndex(of: liveBuffer) ?? 0) + 1) % steps.count]
                        Prefs.liveBuffer = liveBuffer
                    }
                    TVListRow(title: "Live pausieren & zurückspulen", subtitle: "Wie viele Minuten das Apple TV mitschneidet", value: timeshift == 0 ? "aus" : "\(timeshift) Min.") {
                        let steps = [0, 5, 15, 30]
                        timeshift = steps[((steps.firstIndex(of: timeshift) ?? 0) + 1) % steps.count]
                        Prefs.timeshiftMinutes = timeshift
                    }
                }
                section("Über") {
                    TVListRow(title: "Couchpotato für Apple TV", subtitle: "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))") {}
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(.horizontal, TV.pad).padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .sheet(isPresented: $join) { TVJoin() }
        .sheet(isPresented: $login) { TVLogin() }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.muted).padding(.leading, 24)
            content()
        }
        .focusSection()
    }
}

/// Household rows – observes the household itself, so "Verbunden" shows right after joining.
struct TVHouseholdRows: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var household: HouseholdSync
    @Binding var join: Bool

    var body: some View {
        if household.linked {
            TVListRow(title: "Verbunden", subtitle: household.code.map { "Code \($0)" },
                      value: household.lastSync.map { "abgeglichen " + $0.formatted(date: .omitted, time: .shortened) }) {
                Task { await model.syncNow(quiet: false) }
            }
            TVListRow(title: "Jetzt abgleichen", subtitle: "Profile, Favoriten, Listen und „Weiterschauen“ mit den Fernsehern und dem iPhone") {
                Task { await model.syncNow(quiet: false) }
            }
            TVListRow(title: "Haushalt verlassen", subtitle: "Das Apple TV gleicht dann nichts mehr ab") { model.leaveHousehold() }
        } else {
            TVListRow(title: "Mit Haushalt verbinden", subtitle: "Mit dem Code vom Fernseher (Einstellungen → Haushalt)") { join = true }
        }
    }
}

/// Join the household with the code from a TV.
struct TVJoin: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Mit Haushalt verbinden").font(.system(size: 52, weight: .bold))
            Text("Den Haushalts-Code findest du am Fernseher unter Einstellungen → Haushalt oder in der iPhone-App. Profile, Favoriten und „Weiterschauen“ werden Ende-zu-Ende-verschlüsselt abgeglichen.")
                .font(.system(size: 26)).foregroundStyle(Theme.muted).frame(maxWidth: 1100, alignment: .leading)
            TextField("Haushalts-Code, z. B. 7KQ2M-X9P4T", text: $code)
                .font(.system(size: 34, design: .monospaced))
                .autocorrectionDisabled()
                .frame(maxWidth: 800)
            HStack(spacing: 22) {
                TVActionButton(label: working ? "Verbindet …" : "Verbinden", icon: "link", primary: true) {
                    guard !working, HouseholdCode.normalize(code).count == HouseholdCode.length else { model.notice = "Der Code hat \(HouseholdCode.length) Zeichen."; return }
                    working = true
                    Task {
                        if await model.join(code: code) { dismiss() }
                        working = false
                    }
                }
                TVActionButton(label: "Abbrechen") { dismiss() }
            }
        }
        .padding(TV.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// IPTV access (Xtream): server, user, password – or a link from the provider that fills all three.
struct TVLogin: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var server = ""
    @State private var user = ""
    @State private var password = ""
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("IPTV-Zugang").font(.system(size: 52, weight: .bold))
            Text("Einfacher geht es über den Haushalt: Ist das Apple TV verbunden, übernimmt es den Zugang vom Hauptfernseher.")
                .font(.system(size: 24)).foregroundStyle(Theme.muted)
            TextField("Link vom Anbieter (füllt alles aus)", text: $link)
                .autocorrectionDisabled()
                .onChange(of: link) { _, l in
                    if let f = XtreamLogin.fromLink(l) { server = f.server; user = f.user; password = f.password }
                }
            TextField("Server, z. B. http://anbieter.tv:8080", text: $server).autocorrectionDisabled()
            TextField("Benutzername", text: $user).autocorrectionDisabled()
            SecureField("Passwort", text: $password)
            Text("Couchpotato fragt deinen Anbieter nur selten und mit Abstand an – so sperrt er dein Konto nicht.")
                .font(.system(size: 22)).foregroundStyle(Theme.faint)
            HStack(spacing: 22) {
                TVActionButton(label: working ? "Prüft …" : "Prüfen und speichern", icon: "checkmark", primary: true) {
                    guard !working else { return }
                    working = true
                    Task {
                        let l = XtreamLogin(server: server.trimmingCharacters(in: .whitespaces), user: user.trimmingCharacters(in: .whitespaces),
                                            password: password.trimmingCharacters(in: .whitespaces))
                        if await model.setLogin(l) != nil { dismiss() }
                        working = false
                    }
                }
                TVActionButton(label: "Abbrechen") { dismiss() }
            }
        }
        .font(.system(size: 28))
        .frame(maxWidth: 1100, alignment: .leading)
        .padding(TV.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
        .onAppear { if let l = model.login { server = l.server; user = l.user; password = l.password } }
    }
}

/// First start: household (recommended) or own access.
struct TVWelcome: View {
    @State private var join = false
    @State private var login = false

    var body: some View {
        VStack(spacing: 40) {
            Image("Logo").resizable().scaledToFit().frame(height: 150)
            Text("Willkommen bei Couchpotato").font(.system(size: 56, weight: .bold)).foregroundStyle(Theme.text)
            Text("Verbinde das Apple TV mit deinem Haushalt – dann kommen Profile, Favoriten, „Weiterschauen“ und der IPTV-Zugang vom Fernseher.")
                .font(.system(size: 28)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 1200)
            HStack(spacing: 30) {
                TVActionButton(label: "Mit Haushalt verbinden", icon: "house", primary: true) { join = true }
                TVActionButton(label: "IPTV-Zugang eingeben", icon: "key") { login = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $join) { TVJoin() }
        .sheet(isPresented: $login) { TVLogin() }
    }
}

/// Parents' PIN (kids profiles).
struct TVPinSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: PinRequest
    @State private var pin = ""
    @State private var repeatPin = ""
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text(request.title).font(.system(size: 44, weight: .bold)).frame(maxWidth: 1200, alignment: .leading)
            SecureField("PIN (4 Ziffern)", text: $pin).keyboardType(.numberPad).frame(maxWidth: 600)
            if request.setNew { SecureField("PIN wiederholen", text: $repeatPin).keyboardType(.numberPad).frame(maxWidth: 600) }
            if wrong { Text(request.setNew ? "Die beiden PINs stimmen nicht überein." : "Falsche PIN.").foregroundStyle(Theme.error) }
            else if request.setNew { Text("Die PIN gilt nur auf diesem Apple TV. Am Fernseher gibt es eine eigene.").foregroundStyle(Theme.muted) }
            HStack(spacing: 22) {
                TVActionButton(label: "OK", primary: true) { confirm() }
                TVActionButton(label: "Abbrechen") { dismiss() }
            }
        }
        .font(.system(size: 28))
        .padding(TV.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
    }

    private func confirm() {
        guard pin.count >= 4 else { wrong = true; return }
        if request.setNew {
            guard pin == repeatPin else { wrong = true; return }
            ParentPin.set(pin)
        } else if !ParentPin.check(pin) {
            wrong = true
            pin = ""
            return
        }
        dismiss()
        request.onSuccess()
    }
}

/// Kids: the screen time is up / bedtime.
struct TVLocked: View {
    @EnvironmentObject private var model: AppModel
    let reason: String

    var body: some View {
        VStack(spacing: 36) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 120)).foregroundStyle(Theme.accent)
            Text(reason).font(.system(size: 44, weight: .bold)).multilineTextAlignment(.center).frame(maxWidth: 1300)
            TVActionButton(label: "Profil wechseln", icon: "person.2") { model.lockedReason = nil; model.showProfiles = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }
}
