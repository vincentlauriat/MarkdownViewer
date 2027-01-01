import SwiftUI

struct ReadingPreferences: Codable, Equatable {
    enum Typeface: String, Codable, CaseIterable {
        case system = "System"
        case serif = "Serif"
        case rounded = "Rounded"
        case mono = "Monospaced"
    }

    var typeface: Typeface = .system
    var fontSize = 16.0
    var width = 880.0
    var lineSpacing = 1.5
    var showStats = true
    var wrapCode = false
    var showCodeTools = true
}

// Keep the storage wrapper separate from the Codable payload.
struct StoredReading: RawRepresentable, Equatable {
    var value = ReadingPreferences()
    init() {}
    init?(rawValue: String) {
        guard let value = try? JSONDecoder().decode(ReadingPreferences.self, from: Data(rawValue.utf8)),
              (12...30).contains(value.fontSize), (480...1400).contains(value.width),
              (1.2...2.2).contains(value.lineSpacing) else { return nil }
        self.value = value
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

struct ReadingSettings: View {
    @AppStorage("readingStyle") private var style = StoredReading()
    @AppStorage("remoteImagePolicy") private var imagePolicy = ImagePolicy.ask
    @AppStorage("allowHTTPLinks") private var allowHTTP = false
    @AppStorage("syncScroll") private var syncScroll = true
    @AppStorage("typingAssist") private var typingAssist = true

    var body: some View {
        Form {
            Section("Reading") {
                Picker("Typeface", selection: $style.value.typeface) {
                    ForEach(ReadingPreferences.Typeface.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                Slider(value: $style.value.fontSize, in: 12...30, step: 1) {
                    Text("Text size · \(Int(style.value.fontSize)) px")
                }
                Slider(value: $style.value.width, in: 480...1400, step: 20) {
                    Text("Page width · \(Int(style.value.width)) px")
                }
                Slider(value: $style.value.lineSpacing, in: 1.2...2.2, step: 0.1) {
                    Text("Line spacing · \(style.value.lineSpacing, specifier: "%.1f")")
                }
                Toggle("Show reading statistics", isOn: $style.value.showStats)
                Toggle("Wrap long code lines", isOn: $style.value.wrapCode)
                Toggle("Show code language and copy button", isOn: $style.value.showCodeTools)
                Button("Reset Reading Settings") { style = StoredReading() }
            }
            Section("Editor") {
                Toggle("Continue lists and close brackets while typing", isOn: $typingAssist)
                Toggle("Synchronize scrolling in Split", isOn: $syncScroll)
            }
            Section {
                Picker("Remote images", selection: $imagePolicy) {
                    Text("Ask before loading").tag(ImagePolicy.ask)
                    Text("Always block").tag(ImagePolicy.block)
                    Text("Always allow HTTPS").tag(ImagePolicy.allow)
                }
                Toggle("Allow HTTP links", isOn: $allowHTTP)
            } header: {
                Text("Privacy")
            } footer: {
                Text("Loading remote images contacts their servers and can reveal that you opened the document. Quick Look never loads remote images.")
            }
            #if os(macOS)
            DefaultAppSettings()
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle("Reading & Privacy")
    }
}
