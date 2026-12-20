import UniformTypeIdentifiers
import XCTest
@testable import MarkdownViewer

@MainActor
final class DefaultAppTests: XCTestCase {
    private var owner = "com.example.other"
    private var assigned: [URL] = []
    private let installed = URL(fileURLWithPath: "/Applications/MarkdownViewer.app")

    // Never touches the real default app of the Mac running the tests.
    private func app(at url: URL? = nil, error: Error? = nil, effective: Bool = true) -> DefaultApp {
        DefaultApp(appURL: url ?? installed, identifier: "com.example.viewer",
                   handler: { _ in self.owner },
                   assign: { url, _ in
                       self.assigned.append(url)
                       if let error { throw error }
                       if effective { self.owner = "com.example.viewer" }
                   })
    }

    func testMarkdownTypesAreKnown() {
        XCTAssertFalse(DefaultApp.types.isEmpty)
        XCTAssertFalse(DefaultApp.types.contains(.plainText))
        XCTAssertTrue(DefaultApp.types.allSatisfy { !$0.isDynamic })
    }

    func testBecomesDefault() async {
        let app = app()
        XCTAssertFalse(app.isDefault)
        await app.makeDefault()
        XCTAssertTrue(app.isDefault)
        XCTAssertFalse(app.failed)
        XCTAssertEqual(Set(assigned), [installed])
    }

    func testAlreadyDefaultChangesNothing() async {
        owner = "com.example.viewer"
        let app = app()
        XCTAssertTrue(app.isDefault)
        await app.makeDefault()
        XCTAssertTrue(assigned.isEmpty)
    }

    func testRefreshFollowsAChangeMadeInFinder() {
        let app = app()
        owner = "com.example.viewer"
        app.refresh()
        XCTAssertTrue(app.isDefault)
        owner = "com.example.other"
        app.refresh()
        XCTAssertFalse(app.isDefault)
    }

    func testFailureIsReportedButCancellationIsNot() async {
        let refused = app(error: CocoaError(.fileWriteNoPermission))
        await refused.makeDefault()
        XCTAssertTrue(refused.failed)

        let silent = app(effective: false)
        await silent.makeDefault()
        XCTAssertTrue(silent.failed)

        let cancelled = app(error: CocoaError(.userCancelled))
        await cancelled.makeDefault()
        XCTAssertFalse(cancelled.failed)
        XCTAssertFalse(cancelled.isDefault)
    }

    func testSecondClickIsIgnoredWhileMacOSAsks() async {
        var answer: CheckedContinuation<Void, Never>?
        let asked = expectation(description: "first request")
        let app = DefaultApp(appURL: installed, identifier: "com.example.viewer",
                             handler: { _ in self.owner },
                             assign: { url, _ in
                                 self.assigned.append(url)
                                 await withCheckedContinuation { answer = $0; asked.fulfill() }
                                 self.owner = "com.example.viewer"
                             })
        let first = Task { await app.makeDefault() }
        await fulfillment(of: [asked], timeout: 2)
        XCTAssertTrue(app.isWorking)
        await app.makeDefault()
        XCTAssertEqual(assigned.count, 1)
        answer?.resume()
        await first.value
        XCTAssertFalse(app.isWorking)
        XCTAssertTrue(app.isDefault)
    }

    func testTemporaryCopyIsNeverRegistered() async {
        for path in ["/Volumes/MarkdownViewer/MarkdownViewer.app",
                     "/private/var/folders/x/AppTranslocation/y/d/MarkdownViewer.app"] {
            let app = app(at: URL(fileURLWithPath: path))
            XCTAssertFalse(app.isInstalled)
            await app.makeDefault()
        }
        XCTAssertTrue(assigned.isEmpty)
    }
}
