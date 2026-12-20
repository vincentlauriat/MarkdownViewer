import WebKit
import UniformTypeIdentifiers

enum ImagePolicy: String, CaseIterable {
    case ask, block, allow
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// The page's CSP disallows direct network requests. Only the app registers this
/// handler. Quick Look never resolves document paths or contacts image servers.
@MainActor
final class PreviewImages: NSObject, WKURLSchemeHandler {
    nonisolated private static let types: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "avif"]
    nonisolated private static let maxBytes = 10 * 1024 * 1024
    private var jobs: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var document: URL?
    private var remote = false
    /// A local image of the document could not be read.
    var onLocalFailure: (() -> Void)?
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    func configure(document: URL?, remote: Bool) {
        guard self.document != document || self.remote != remote else { return }
        self.document = document
        self.remote = remote
        jobs.values.forEach { $0.cancel() }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        jobs[key] = Task { [weak self, document, remote] in
            defer { self?.jobs[key] = nil }
            do {
                guard let url = task.request.url,
                      let src = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
                else { throw URLError(.badURL) }
                let (data, mime) = try await Self.load(src, document: document, remote: remote)
                try Task.checkCancellation()
                guard self?.jobs[key] != nil else { return }
                task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                            textEncodingName: nil))
                task.didReceive(data)
                task.didFinish()
            } catch {
                guard self?.jobs[key] != nil else { return }
                task.didFailWithError(error)
                if (error as? URLError)?.code == .noPermissionsToReadFile || error is CocoaError { self?.onLocalFailure?() }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        jobs.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    nonisolated static func load(_ src: String, document: URL?, remote: Bool) async throws -> (Data, String) {
        try Task.checkCancellation()
        if let url = URL(string: src), PreviewPolicy.webLink(url) {
            guard remote else { throw URLError(.noPermissionsToReadFile) }
            let (bytes, response) = try await session.bytes(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let mime = response.mimeType,
                  ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/avif"].contains(mime),
                  response.expectedContentLength <= maxBytes else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return (data, mime)
        }
        guard let file = PreviewPolicy.local(src, document: document, extensions: types),
              let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType else {
            throw URLError(.noPermissionsToReadFile)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        return (data, mime)
    }
}
