import Foundation

/// Roadmap AP-4.1 – subtitles from OpenSubtitles through our edge function (the API key stays on
/// the server, a subtitle loaded once is kept there for all devices); also kept on the iPhone.
enum OpenSubtitles {
    struct Found { let file: URL; let name: String }

    private static func cacheFile(_ item: PlayItem, _ lang: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("subs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(item.key.replacingOccurrences(of: ":", with: "_") + "_\(lang).vtt")
    }

    @MainActor
    static func fetch(_ item: PlayItem, model: AppModel, lang: String) async throws -> Found {
        let file = cacheFile(item, lang)
        if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 20 { return Found(file: file, name: "") }
        guard let url = URL(string: Config.supabaseURL + "/functions/v1/couchpotato-subtitles"), !Config.supabaseURL.isEmpty else {
            throw NSError(domain: "subs", code: 1, userInfo: [NSLocalizedDescriptionKey: "Untertitel-Suche nicht eingerichtet"])
        }
        let ep = item.kind == "episode"
        var body: [String: Any] = ["v": 1, "lang": lang, "kind": ep ? "episode" : "movie", "query": item.title]
        let e = ep ? item.seriesId.flatMap { model.entry(Entry.series, $0) } : model.entry(Entry.movie, item.streamId)
        if let t = e?.tmdb { body["tmdb"] = t }
        if !ep, let y = e?.year, y.count == 4 { body["year"] = y }
        if ep {
            let s = item.subtitle ?? ""
            guard let m = s.firstMatch(of: /S(\d+)\s*E(\d+)/) else {
                throw NSError(domain: "subs", code: 2, userInfo: [NSLocalizedDescriptionKey: "Staffel und Folge unbekannt"])
            }
            body["season"] = Int(m.1) ?? 0; body["episode"] = Int(m.2) ?? 0
        }
        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Config.supabaseKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(Config.supabaseKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) == true, let vtt = o?["vtt"] as? String else {
            throw NSError(domain: "subs", code: 3, userInfo: [NSLocalizedDescriptionKey: o?["error"] as? String ?? "Keine Untertitel gefunden"])
        }
        try vtt.write(to: file, atomically: true, encoding: .utf8)
        return Found(file: file, name: o?["name"] as? String ?? "")
    }
}
