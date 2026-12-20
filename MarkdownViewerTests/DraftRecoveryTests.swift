import XCTest
@testable import MarkdownViewer

final class DraftRecoveryTests: XCTestCase {
    func testInterruptedSessionRestoresExactBytesWithoutReplacingOriginal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var first: DraftStore! = DraftStore(root: root, session: UUID())
        let second = DraftStore(root: root, session: UUID())
        let id = UUID()
        let bytes = Data("\u{feff}# Draft\r\n📝".utf8)
        try first.write(MarkdownDocument(text: "old"), name: "notes.md", id: id)
        try first.write(MarkdownDocument(data: bytes), name: "notes.md", id: id)
        XCTAssertTrue(try first.pending().isEmpty)
        // A running copy of the app keeps its drafts to itself.
        XCTAssertTrue(try second.pending().isEmpty)
        first = nil
        let draft = try XCTUnwrap(second.pending().first)
        XCTAssertEqual(try second.read(draft).name, "notes.md")
        let original = root.appendingPathComponent("notes.md")
        try Data("external".utf8).write(to: original)
        XCTAssertThrowsError(try second.recover(draft, to: original))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "external")
        XCTAssertEqual(try second.pending().count, 1)
        let copy = root.appendingPathComponent("copy.md")
        try second.recover(draft, to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertTrue(try second.pending().isEmpty)
    }

    func testConsentIsBoundToBothVersionsAndPath() throws {
        let local = MarkdownDocument(text: "original")
        let disk = MarkdownDocument(text: "changed")
        let url = URL(fileURLWithPath: "/tmp/example.md")
        let snapshot = DocumentConflict(url: url, local: local, disk: disk)
        XCTAssertTrue(snapshot.matches(url: url, local: local, disk: disk))
        XCTAssertFalse(snapshot.matches(url: url, local: disk, disk: disk))
        XCTAssertFalse(snapshot.matches(url: url, local: local, disk: local))
        XCTAssertFalse(snapshot.matches(url: url.appendingPathExtension("copy"), local: local, disk: disk))
        let bom = try MarkdownDocument(data: Data("\u{feff}changed".utf8))
        XCTAssertFalse(snapshot.matches(url: url, local: local, disk: bom))
    }
}

extension DraftRecoveryTests {
    @MainActor
    func testWriterKeepsLatestEditAndCancelsPendingWriteOnClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DraftStore(root: root, session: UUID())
        func drafts() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "draft" }
        }
        let writer = DraftWriter(store: store)
        writer.edit(MarkdownDocument(text: "first"), url: nil)
        writer.edit(MarkdownDocument(text: "last"), url: nil)
        for _ in 0..<40 {
            if !drafts().isEmpty { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let url = try XCTUnwrap(drafts().first)
        XCTAssertEqual(try store.read(url).contents, Data("last".utf8))
        writer.edit(MarkdownDocument(text: "discarded"), url: nil)
        writer.clear()
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertTrue(drafts().isEmpty)
    }

    @MainActor
    func testLaterKeepsEveryDraftAndStillOffersTheNext() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a.md", "b.md"] {
            try DraftStore(root: root, session: UUID()).write(MarkdownDocument(text: name), name: name, id: UUID())
        }
        for _ in 0..<2 {
            let launch = DraftStore(root: root, session: UUID())
            var asked: [String] = []
            launch.offerRecovery(automatic: true) { draft in
                asked.append(draft?.name ?? "damaged")
                return .later
            }
            XCTAssertEqual(asked.sorted(), ["a.md", "b.md"])
        }
    }

    @MainActor
    func testDamagedDraftCanBeDeletedWithoutHidingOthers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let damaged = UUID(), session = UUID()
        try DraftStore(root: root, session: session).write(MarkdownDocument(text: "x"), name: "x.md", id: damaged)
        try Data("junk".utf8).write(to: DraftStore(root: root, session: session).file(damaged))
        try DraftStore(root: root, session: UUID()).write(MarkdownDocument(text: "ok"), name: "ok.md", id: UUID())
        let launch = DraftStore(root: root, session: UUID())
        var asked: [String?] = []
        launch.offerRecovery(automatic: true) { draft in
            asked.append(draft?.name)
            return draft == nil ? .delete : .later
        }
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(try launch.pending().map { try launch.read($0).name }, ["ok.md"])
    }

    @MainActor
    func testUnreadableDraftIsKeptWithoutOfferingDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // Not kept: an open session hides its own drafts.
        try DraftStore(root: root, session: UUID()).write(MarkdownDocument(text: "x"), name: "x.md", id: UUID())
        let launch = DraftStore(root: root, session: UUID())
        let file = try XCTUnwrap(launch.pending().first)
        let mode = { try FileManager.default.setAttributes([.posixPermissions: $0], ofItemAtPath: file.path) }
        try mode(0o000)
        var asked = 0
        launch.offerRecovery(automatic: true) { _ in asked += 1; return .delete }
        XCTAssertEqual(asked, 0)
        try mode(0o600)
        XCTAssertEqual(try launch.read(file).name, "x.md")
    }

    func testLockSurvivesFolderDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let live = DraftStore(root: root, session: UUID())
        let other = DraftStore(root: root, session: UUID())
        try live.write(MarkdownDocument(text: "one"), name: "a.md", id: UUID())
        try FileManager.default.removeItem(at: live.directory)
        try live.write(MarkdownDocument(text: "two"), name: "a.md", id: UUID())
        XCTAssertTrue(try other.pending().isEmpty)
        withExtendedLifetime(live) {}
    }
}
