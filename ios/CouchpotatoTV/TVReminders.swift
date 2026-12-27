import SwiftUI

/// Reminders on the Apple TV like on the Fire TV: a note a minute before, and at the start it switches
/// to the channel by itself – unless a film or an episode is running, then only the note stays.
@MainActor
final class TVReminderWatch: ObservableObject {
    @Published var note: AppModel.Reminder?
    private var noted = Set<String>()
    private var switched = Set<String>()

    private func key(_ r: AppModel.Reminder) -> String { "\(r.channel.id)@\(r.start.timeIntervalSince1970)" }

    func tick(_ model: AppModel) {
        let now = Date()
        for r in model.reminders {
            let k = key(r)
            let until = r.start.timeIntervalSince(now)
            if until <= 60 && until > -120 && !noted.contains(k) {
                noted.insert(k)
                note = r
            }
            if until <= 0 && until > -120 && !switched.contains(k) {
                switched.insert(k)
                if model.vod == nil && !model.profile.kid {
                    note = nil
                    model.startLive([r.channel], at: r.channel, category: "Erinnerung", fullscreen: true)
                }
            }
        }
        if let n = note, n.stop < now || now.timeIntervalSince(n.start) > 120 { note = nil }
    }
}

struct TVReminderNote: View {
    @EnvironmentObject private var model: AppModel
    let reminder: AppModel.Reminder
    let close: () -> Void

    var body: some View {
        HStack(spacing: 24) {
            ChannelLogo(channel: reminder.channel, size: 80)
            VStack(alignment: .leading, spacing: 6) {
                Text(reminder.start > Date() ? "Gleich um \(reminder.start.formatted(date: .omitted, time: .shortened))" : "Läuft jetzt")
                    .font(.system(size: 22)).foregroundStyle(Theme.muted)
                Text(reminder.title).font(.system(size: 30, weight: .bold)).lineLimit(1)
                Text(reminder.channel.name).font(.system(size: 22)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 20)
            TVActionButton(label: "Einschalten", icon: "play.fill", primary: true) {
                close()
                model.startLive([reminder.channel], at: reminder.channel, category: "Erinnerung", fullscreen: true)
            }
            TVActionButton(label: "Schließen") { close() }
        }
        .foregroundStyle(Theme.text)
        .padding(30)
        .frame(width: 1300)
        .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 24))
        .shadow(radius: 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 50)
        .focusSection()
    }
}
