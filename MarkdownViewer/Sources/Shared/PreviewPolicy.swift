import WebKit

enum PreviewPolicy {
    @MainActor static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        #if os(iOS)
        config.dataDetectorTypes = []
        #endif
        return config
    }

    static func isBundle(_ url: URL?, root: URL?) -> Bool {
        guard let url, let root, url.isFileURL, url.host?.isEmpty != false else { return false }
        return url.standardizedFileURL.path == root.appendingPathComponent("index.html").standardizedFileURL.path
    }

    static func webLink(_ url: URL, permitHTTP: Bool = false) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || (permitHTTP && scheme == "http"),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }

    /// Resolve only relative paths inside the directory containing the open document.
    static func local(_ reference: String, document: URL?, extensions: Set<String>) -> URL? {
        guard let document, document.isFileURL,
              let parts = URLComponents(string: reference), parts.scheme == nil, parts.host == nil,
              !parts.path.isEmpty, !parts.path.hasPrefix("/"), !parts.path.contains("\0") else { return nil }
        let folder = document.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let file = folder.appendingPathComponent(parts.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.pathComponents.starts(with: folder.pathComponents),
              extensions.contains(file.pathExtension.lowercased()),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return file
    }
}


extension WKWebView {
    @MainActor func waitForPreview(includingImages: Bool = false) async throws {
        try await withCheckedThrowingContinuation { next in
            whenPreviewReady(includingImages: includingImages) { next.resume(with: $0) }
        }
    }

    /// Does not retain the view while waiting: releasing it is the only way to stop a blocked page.
    /// On paper, also waits for the light appearance: the system passes it to the page a
    /// little after the view got it, and the text would be nearly white until then.
    @MainActor func whenPreviewReady(includingImages: Bool = false, onPaper: Bool = false,
                                     _ done: @escaping @MainActor (Result<Void, Error>) -> Void) {
        callAsyncJavaScript("""
            const active = window.renderReady;
            if (!active) return false;
            const complete = async () => {
                await active;
                if (images) {
                    const pending = Array.from(document.images).map(img => {
                        img.loading = 'eager';
                        return img.decode();
                    });
                    await Promise.allSettled(pending);
                    await document.fonts.ready;
                }
                const end = Date.now() + 15000;
                while (paper && Date.now() < end && matchMedia('(prefers-color-scheme: dark)').matches) {
                    await new Promise(resolve => setTimeout(resolve, 10));
                }
                return window.renderReady === active;
            };
            return await Promise.race([complete(), new Promise(resolve => setTimeout(() => resolve(false), 15000))]);
            """, arguments: ["images": includingImages, "paper": onPaper], in: nil, in: .page) { result in
            done(result.flatMap { $0 as? Bool == true ? .success(()) : .failure(CocoaError(.fileReadUnknown)) })
        }
    }
}
