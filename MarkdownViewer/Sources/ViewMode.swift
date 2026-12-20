import SwiftUI

enum ViewMode: String, CaseIterable, Identifiable {
    case preview
    case split
    case code

    var id: String { rawValue }

    var label: String {
        switch self {
        case .preview: String(localized: "Preview")
        case .split: String(localized: "Split")
        case .code: String(localized: "Source")
        }
    }

    var systemImage: String {
        switch self {
        case .preview: "eye"
        case .split: "rectangle.split.2x1"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// Measured in the content container, after the toolbar and keyboard have taken space.
struct SplitFrames: Equatable {
    let source: CGRect
    let preview: CGRect

    /// A region divides the view when it crosses it and leaves room on both sides.
    /// iPadOS also reports strips along an edge, which are not folds.
    static func divides(_ frame: CGRect, size: CGSize) -> Bool {
        let crossesWidth = frame.width >= size.width * 0.7 && frame.minY > 0 && frame.maxY < size.height
        let crossesHeight = frame.height >= size.height * 0.7 && frame.minX > 0 && frame.maxX < size.width
        return crossesWidth || crossesHeight
    }

    static func resolve(size: CGSize, division: CGRect? = nil, largeText: Bool = false) -> Self? {
        let w = size.width, h = size.height
        let minWidth: CGFloat = largeText ? 360 : 280
        let minHeight: CGFloat = largeText ? 255 : 170
        guard w >= minWidth, h >= minHeight else { return nil }
        if let fold = division, fold.width > fold.height {
            let start = fold.minY - 8
            let end = fold.maxY + 8
            guard start >= minHeight, h - end >= minHeight else { return nil }
            return Self(source: CGRect(x: 0, y: end, width: w, height: h - end),
                        preview: CGRect(x: 0, y: 0, width: w, height: start))
        }
        let start = division.map { $0.minX - 8 } ?? (w / 2 - 0.5)
        let end = division.map { $0.maxX + 8 } ?? (w / 2 + 0.5)
        guard start >= minWidth, w - end >= minWidth else { return nil }
        return Self(source: CGRect(x: 0, y: 0, width: start, height: h),
                    preview: CGRect(x: end, y: 0, width: w - end, height: h))
    }
}

#if os(iOS)
extension SplitFrames {
    static func measure(_ proxy: GeometryProxy, largeText: Bool) -> Self? {
        var division: CGRect?
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            let regions = proxy.reservedRegions(kind: .division) + proxy.reservedRegions(kind: .occlusion)
            division = regions.first { $0.isActive && divides($0.frame, size: proxy.size) }?.frame
        }
        #endif
        return resolve(size: proxy.size, division: division, largeText: largeText)
    }
}
#endif

#if os(iOS)
/// Keep both native views mounted when folding or rotating, so the editor
/// retains first responder, selection and its undo manager.
struct AdaptiveSplitView: View {
    @Binding var text: String
    let highlightCurrentLine: Bool
    let preview: WebView
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let frames = SplitFrames.measure(proxy, largeText: typeSize.isAccessibilitySize)
            let full = CGRect(origin: .zero, size: proxy.size)
            let source = frames?.source ?? full
            let rendered = frames?.preview ?? full
            ZStack(alignment: .topLeading) {
                preview
                    .frame(width: rendered.width, height: rendered.height)
                    .position(x: rendered.midX, y: rendered.midY)
                    .opacity(frames == nil ? 0 : 1)
                    .allowsHitTesting(frames != nil)
                    .accessibilityHidden(frames == nil)
                MarkdownEditor(text: $text, highlightCurrentLine: highlightCurrentLine)
                    .frame(width: source.width, height: source.height)
                    .position(x: source.midX, y: source.midY)
            }
            .background(Color.secondary.opacity(0.12))
        }
    }
}
#endif
