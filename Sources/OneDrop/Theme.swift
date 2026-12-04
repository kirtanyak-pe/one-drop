import SwiftUI

/// Design tokens. Every size, gap, radius and duration in the UI comes from here.
enum T {
    // Spacing (4/8 rhythm)
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let edge: CGFloat = 16
    static let l: CGFloat = 24

    // Panel
    static let panelWidth: CGFloat = 300
    static let panelRadius: CGFloat = 16
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 52
    static let footerHeight: CGFloat = 60
    static let emptyHeight: CGFloat = 168
    static let maxVisibleRows = 6
    static let screenInset: CGFloat = 24

    // Sizes
    static let thumb: CGFloat = 32
    static let thumbRadius: CGFloat = 6
    static let radius: CGFloat = 10
    static let buttonHeight: CGFloat = 36
    static let iconButton: CGFloat = 28
    static let emptyIcon: CGFloat = 26

    // Type
    static let label = Font.system(size: 14, weight: .semibold)
    static let name = Font.system(size: 14, weight: .medium)
    static let body = Font.system(size: 14)
    static let icon = Font.system(size: 14, weight: .medium)
    static let smallIcon = Font.system(size: 11, weight: .semibold)

    // Colour
    static let quietFill = Color.primary.opacity(0.06)
    static let pressedFill = Color.primary.opacity(0.12)
    static let dropStroke = Color.primary.opacity(0.22)
    static let dropStrokeActive = Color.primary.opacity(0.75)
    static let missing = Color.primary.opacity(0.35)

    // Motion
    static let fast: Double = 0.16
    static let mid: Double = 0.28

    static func panelHeight(items: Int) -> CGFloat {
        guard items > 0 else { return emptyHeight }
        let rows = CGFloat(min(items, maxVisibleRows))
        return headerHeight + rows * rowHeight + (items >= 2 ? footerHeight : s)
    }
}
