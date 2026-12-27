import SwiftUI

/// Start of a kids profile like on Fire TV: a big hello with the animal, how long there's still TV
/// today, and big covers – only what the profile may see.
struct TVKidsHome: View {
    @EnvironmentObject private var model: AppModel
    private let big = CGSize(width: 260, height: 390)

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 30) {
                    Avatar(profile: model.profile, size: 150, rounded: true)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Hallo \(model.profile.name)!").font(.system(size: 64, weight: .heavy)).foregroundStyle(Theme.text)
                        Text(timeLine).font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.accent)
                    }
                }
                .padding(.horizontal, TV.pad)
                let cont = model.continueWatching
                if !cont.isEmpty {
                    TVShelf(title: "Weiterschauen") { ForEach(cont) { e in TVContinueTile(entry: e) { model.resume(e) } } }
                }
                let mine = model.myList
                if !mine.isEmpty { TVShelf(title: "Meine Liste") { ForEach(mine) { e in tile(e) } } }
                let forYou = model.forYou.items
                if !forYou.isEmpty { TVShelf(title: "Für dich") { ForEach(forYou) { e in tile(e) } } }
                let series = model.newest(Entry.series)
                if !series.isEmpty { TVShelf(title: "Serien") { ForEach(series) { e in tile(e) } } }
                let films = model.newest(Entry.movie)
                if !films.isEmpty { TVShelf(title: "Filme") { ForEach(films) { e in tile(e) } } }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
    }

    private var timeLine: String {
        switch model.screenTime.state(model.profile) {
        case .allowed(let left): return left.map { $0 >= 60 ? "Heute noch \($0 / 60) Std. \($0 % 60) Min. Fernsehen" : "Heute noch \($0) Minuten Fernsehen" } ?? "Viel Spaß beim Schauen!"
        case .limit: return "Die Fernsehzeit für heute ist um"
        case .bedtime(let at): return "Ab \(at) Uhr ist Schlafenszeit"
        }
    }

    private func tile(_ e: Entry) -> some View {
        NavigationLink(value: e) {
            Focused { f in
                RemoteImage(url: e.image) {
                    Theme.surface.overlay(Text(e.name).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(16))
                }
                .frame(width: big.width, height: big.height)
                .tvFocusFrame(f, radius: 26)
            }
        }
        .buttonStyle(TVPlain())
    }
}

/// A short text (new list, new channel name).
struct TVTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let prompt: String
    @Binding var text: String
    let action: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text(title).font(.system(size: 52, weight: .bold))
            TextField(prompt, text: $text).font(.system(size: 32)).frame(maxWidth: 900).autocorrectionDisabled()
            HStack(spacing: 22) {
                TVActionButton(label: action, icon: "checkmark", primary: true) { done(); dismiss() }
                TVActionButton(label: "Abbrechen") { dismiss() }
            }
        }
        .padding(TV.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// Profiles of the household: add, change, delete (needs the parents' PIN when one is set).
struct TVProfileList: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing: Profile?
    @State private var isNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Profile").font(.system(size: 52, weight: .bold)).foregroundStyle(Theme.text)
            HStack(spacing: 40) {
                ForEach(model.profiles, id: \.id) { p in
                    Button { edit(p, new: false) } label: {
                        Focused { f in
                            VStack(spacing: 14) {
                                Avatar(profile: p, size: 160, rounded: true)
                                    .overlay(RoundedRectangle(cornerRadius: 160 * 0.24).stroke(f ? Theme.accent : .clear, lineWidth: 6))
                                    .scaleEffect(f ? 1.08 : 1)
                                Text(p.name).font(.system(size: 26, weight: .semibold)).foregroundStyle(f ? Theme.text : Theme.muted)
                                Text(p.kid ? "Kinder · bearbeiten" : "bearbeiten").font(.system(size: 19)).foregroundStyle(Theme.faint)
                            }
                        }
                    }
                    .buttonStyle(TVPlain())
                }
                Button { edit(model.newProfile(), new: true) } label: {
                    Focused { f in
                        VStack(spacing: 14) {
                            Image(systemName: "plus").font(.system(size: 60, weight: .semibold))
                                .frame(width: 160, height: 160)
                                .background(f ? Theme.accent : Theme.surface, in: RoundedRectangle(cornerRadius: 160 * 0.24))
                                .foregroundStyle(f ? Theme.onAccent : Theme.text)
                            Text("Hinzufügen").font(.system(size: 26, weight: .semibold)).foregroundStyle(f ? Theme.text : Theme.muted)
                        }
                    }
                }
                .buttonStyle(TVPlain())
            }
            Text("Profile, Merklisten und Verlauf gelten im ganzen Haushalt – auf den Fernsehern, dem iPhone und dem Apple TV.")
                .font(.system(size: 22)).foregroundStyle(Theme.faint)
            Spacer()
        }
        .padding(TV.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $editing) { p in TVProfileEditor(profile: p, isNew: isNew) }
    }

    private func edit(_ p: Profile, new: Bool) {
        let open = { isNew = new; editing = p }
        if ParentPin.isSet { model.pinRequest = PinRequest(title: "Eltern-PIN, um Profile zu ändern", setNew: false) { open() } } else { open() }
    }
}

struct TVProfileEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var profile: Profile
    let isNew: Bool

    private static let minutes = [0, 30, 45, 60, 90, 120, 180]
    private static let beds = [-1] + Array(stride(from: 17 * 60, through: 22 * 60, by: 30))
    private static let fsk = [0, 6, 12, 16]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text(isNew ? "Profil hinzufügen" : "Profil bearbeiten").font(.system(size: 48, weight: .bold))
                HStack(spacing: 30) {
                    Avatar(profile: profile, size: 140, rounded: true)
                    TextField("Name", text: $profile.name).font(.system(size: 34)).frame(maxWidth: 700)
                }
                TVListRow(title: "Tier", value: "wechseln") { profile.animal = (profile.animalIndex + 1) % Profile.animals }
                TVListRow(title: "Farbe", value: "wechseln") { profile.color = (profile.color + 1) % 8 }
                if profile.id != "main" {
                    TVListRow(title: "Kinderprofil", value: profile.kid ? "an" : "aus") { profile.kid.toggle() }
                    if profile.kid {
                        TVListRow(title: "Fernsehzeit pro Tag", value: profile.dailyMinutes == 0 ? "unbegrenzt" : "\(profile.dailyMinutes) Min.") {
                            profile.dailyMinutes = next(Self.minutes, profile.dailyMinutes)
                        }
                        TVListRow(title: "Schlafenszeit", value: profile.bedtime < 0 ? "keine" : String(format: "%d:%02d Uhr", profile.bedtime / 60, profile.bedtime % 60)) {
                            profile.bedtime = next(Self.beds, profile.bedtime)
                        }
                        TVListRow(title: "Freigegeben ab", value: "FSK \(profile.maxFsk)") { profile.maxFsk = next(Self.fsk, profile.maxFsk) }
                    }
                }
                HStack(spacing: 22) {
                    TVActionButton(label: "Speichern", icon: "checkmark", primary: true) { save() }
                    TVActionButton(label: "Abbrechen") { dismiss() }
                    if !isNew && profile.id != "main" {
                        TVActionButton(label: "Löschen", icon: "trash") { model.deleteProfile(profile.id); dismiss() }
                    }
                }
                .padding(.top, 20)
            }
            .font(.system(size: 28))
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(TV.pad)
        }
        .background(Theme.background.ignoresSafeArea())
    }

    private func next(_ list: [Int], _ v: Int) -> Int { list[((list.firstIndex(of: v) ?? -1) + 1) % list.count] }

    private func save() {
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        guard !profile.name.isEmpty else { model.notice = "Bitte einen Namen eingeben"; return }
        let p = profile
        dismiss()
        if p.kid && !ParentPin.isSet {
            model.pinRequest = PinRequest(title: "Eltern-PIN für Kinderprofile festlegen", setNew: true) { model.saveProfile(p) }
        } else {
            model.saveProfile(p)
        }
    }
}
