import XCTest
@testable import Couchpotato

/// The shared name test cases (shared/names/*.tsv) – Fire TV and Samsung run the same file.
final class SharedNamesTests: XCTestCase {
    private func rows(_ name: String) throws -> [[String]] {
        // the tests run on the Mac that built them, so the file is read straight from the repo
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/names/\(name)")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    func testDisplay() throws {
        for r in try rows("display.tsv") { XCTAssertEqual(Names.display(r[0]), r[1], r[0]) }
    }

    func testEpisodes() throws {
        for r in try rows("episode.tsv") {
            XCTAssertEqual(Names.episode(r[0].isEmpty ? nil : r[0], series: r[1], number: Int(r[2])!), r[3], r[0])
        }
    }
}
