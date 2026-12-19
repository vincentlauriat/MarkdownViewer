import Foundation

// Measure the existing native pass only. WebKit layout and file I/O are excluded.
let section = """
## Build and test

A sample paragraph with **bold** and a [link](https://example.org).

- Open a file
- Edit a document
- Check its preview

"""
func analyze(_ source: String) -> Int {
    let count = MarkdownOutline.stripFrontmatter(source).split { $0.isWhitespace }.count
    return count + MarkdownOutline.headings(in: source).count + WebPipeline.encodeForJS(source).utf8.count
}

struct Measurement: Encodable {
    let bytes: Int
    let medianMilliseconds: Double
    let p95Milliseconds: Double
}

var results: [Measurement] = []
for size in [10_000, 100_000, 1_000_000, 5_000_000] {
    let source = String(String(repeating: section, count: size / section.utf8.count + 1).prefix(size))
    let check = analyze(source)
    var samples: [Double] = []
    for _ in 0..<20 {
        let start = DispatchTime.now().uptimeNanoseconds
        let actual = autoreleasepool { analyze(source) }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        precondition(actual == check)
        samples.append(Double(elapsed) / 1e6)
    }
    samples.sort()
    results.append(Measurement(bytes: source.utf8.count,
                               medianMilliseconds: (samples[9] + samples[10]) / 2,
                               p95Milliseconds: samples[18]))
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try encoder.encode(results), as: UTF8.self))
