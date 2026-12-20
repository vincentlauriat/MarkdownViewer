import Foundation

/// Every web address the app opens or fetches. `Scripts/release.sh` keeps the
/// same repository in its `GITHUB_REPO` variable.
enum AppLinks {
    static let repository = "vincentlauriat/MarkdownViewer"

    static let website = URL(string: "https://lauriat.fr/outils/markdownviewer/")!
    static let repoPage = URL(string: "https://github.com/\(repository)")!
    static let readmePage = URL(string: "https://github.com/\(repository)#readme")!
    static let readmeRaw = URL(string: "https://raw.githubusercontent.com/\(repository)/main/README.md")!
    static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
}
