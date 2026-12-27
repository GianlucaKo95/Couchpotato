import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Roadmap AP-1.9 – the household's data (profiles, lists, favourites, "Weiterschauen", channel
/// names, kids' settings) as one file, locked with a password of your own – in the same AES-256-GCM
/// format as the household sync. For when there is no second device to restore from. Importing
/// replaces the data on this iPhone; with a household it goes on to the TVs at the next sync.
enum Backup {
    static let type = UTType.json   // a plain .json file: no type to register

    struct File: Codable {
        let couchpotatoBackup: Int
        let created: Date
        let blob: String
    }

    /// Slow on purpose (password → key, like the household code): call off the main thread.
    static func make(snapshot: [String: Any], password: String) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: snapshot)
        let keys = HouseholdKeys.derive(code: "backup:" + password)
        let file = File(couchpotatoBackup: 1, created: Date(), blob: try keys.seal(json))
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(file)
    }

    enum Failure: LocalizedError {
        case notABackup, wrongPassword
        var errorDescription: String? {
            switch self {
            case .notABackup: return "Das ist keine Couchpotato-Sicherung."
            case .wrongPassword: return "Falsches Passwort."
            }
        }
    }

    static func open(_ data: Data, password: String) throws -> [String: Any] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let file = try? dec.decode(File.self, from: data), file.couchpotatoBackup == 1 else { throw Failure.notABackup }
        let keys = HouseholdKeys.derive(code: "backup:" + password)
        guard let json = keys.open(file.blob),
              let snap = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw Failure.wrongPassword }
        return snap
    }
}

/// The exported file for the share sheet / "In Dateien sichern".
#if os(iOS)
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Settings → Geräte & Haushalt → Sicherung.
struct BackupSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var asking: Mode?
    @State private var password = ""
    @State private var exportDoc: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var picked: Data?
    @State private var message: String?

    enum Mode { case export, restore }

    var body: some View {
        Section {
            ActionRow(title: "Sicherung als Datei") { password = ""; asking = .export }
            ActionRow(title: "Sicherung einspielen", confirm: "Profile, Listen, Favoriten und „Weiterschauen“ auf diesem iPhone werden durch die Sicherung ersetzt – mit Haushalt auch auf den Fernsehern.", destructive: true) {
                importing = true
            }
        } header: {
            Text("Sicherung")
        } footer: {
            Text("Profile, Listen, Favoriten, „Weiterschauen“, Sendernamen und Kinderschutz – verschlüsselt mit einem Passwort, das du selbst wählst. Ohne das Passwort lässt sich die Datei nicht öffnen.")
        }
        .alert(asking == .export ? "Passwort für die Sicherung" : "Passwort der Sicherung", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            SecureField("Passwort", text: $password)
            Button(asking == .export ? "Sichern" : "Einspielen") { run(asking) }
            Button("Abbrechen", role: .cancel) { picked = nil }
        } message: {
            Text(asking == .export ? "Mindestens 6 Zeichen. Merk es dir gut." : "Das Passwort, mit dem die Sicherung erstellt wurde.")
        }
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: Backup.type,
                      defaultFilename: "Couchpotato-Sicherung-\(Date().formatted(.iso8601.year().month().day()))") { r in
            if case .failure(let e) = r { message = e.localizedDescription } else { message = "Sicherung gespeichert." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            picked = try? Data(contentsOf: url)
            if picked == nil { message = "Die Datei ließ sich nicht lesen." } else { password = ""; asking = .restore }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func run(_ mode: Mode?) {
        let pw = password
        asking = nil
        switch mode {
        case .export:
            guard pw.count >= 6 else { message = "Das Passwort braucht mindestens 6 Zeichen."; return }
            let snap = model.data.snapshot
            Task.detached {
                let result = Result { try Backup.make(snapshot: snap, password: pw) }
                await MainActor.run {
                    switch result {
                    case .success(let d): exportDoc = BackupDocument(data: d); exporting = true
                    case .failure(let e): message = e.localizedDescription
                    }
                }
            }
        case .restore:
            guard let data = picked else { return }
            picked = nil
            Task.detached {
                let result = Result { try Backup.open(data, password: pw) }
                await MainActor.run {
                    switch result {
                    case .success(let snap):
                        model.restoreBackup(snap)
                        message = "Sicherung eingespielt."
                    case .failure(let e): message = e.localizedDescription
                    }
                }
            }
        case nil: break
        }
    }
}
#endif
