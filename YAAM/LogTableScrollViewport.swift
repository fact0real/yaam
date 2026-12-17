import SwiftUI

/// Own horizontal visibility locally: a column boundary must not recompute the
/// log toolbar, filters, or summary counts, and vertical scrolling changes no state.
struct LogTableScrollViewport<Content: View>: View {
    let columnWidths: [CGFloat]
    let pinnedWidth: CGFloat
    var fitColumnsToWidth = false
    @ViewBuilder let content: (LogTableColumnWindow) -> Content
    @State private var horizontalOffset: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - 14)
            let preferredWidth = columnWidths.reduce(pinnedWidth, +)
            let scale = fitColumnsToWidth && preferredWidth > availableWidth && preferredWidth > 0
                ? availableWidth / preferredWidth
                : 1
            let fittedWidths = columnWidths.map { $0 * scale }
            let fittedPinnedWidth = pinnedWidth * scale
            let layout = LogTableColumnLayout(widths: fittedWidths)
            let calculatedWindow = layout.window(horizontalOffset: horizontalOffset,
                                                 viewportWidth: geometry.size.width,
                                                 pinnedWidth: fittedPinnedWidth)
            let window = LogTableColumnWindow(
                range: calculatedWindow.range,
                leadingWidth: calculatedWindow.leadingWidth,
                trailingWidth: calculatedWindow.trailingWidth,
                scale: scale
            )
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                content(window)
            }
            .defaultScrollAnchor(.top)
            // A short filtered page must remain at the top of the viewport.
            // The default role only selects the initial scroll position, while
            // SwiftUI can center content that is shorter than its container.
            .defaultScrollAnchor(.top, for: .alignment)
            .coordinateSpace(name: "logTableScrollSpace")
            .onScrollGeometryChange(for: HorizontalViewport.self) { scroll in
                HorizontalViewport(offset: scroll.contentOffset.x,
                    window: {
                        let width = max(0, scroll.containerSize.width - 14)
                        let factor = fitColumnsToWidth && preferredWidth > width && preferredWidth > 0
                            ? width / preferredWidth
                            : 1
                        let fittedLayout = LogTableColumnLayout(widths: columnWidths.map { $0 * factor })
                        let fittedPinnedWidth = pinnedWidth * factor
                        let result = fittedLayout.window(horizontalOffset: scroll.contentOffset.x,
                                                         viewportWidth: scroll.containerSize.width,
                                                         pinnedWidth: fittedPinnedWidth)
                        return LogTableColumnWindow(range: result.range,
                            leadingWidth: result.leadingWidth,
                            trailingWidth: result.trailingWidth,
                            scale: factor)
                    }())
            } action: { _, newWindow in
                horizontalOffset = newWindow.offset
            }
        }
    }
}

private struct HorizontalViewport: Equatable {
    let offset: CGFloat
    let window: LogTableColumnWindow

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.window == rhs.window }
}
