import AppKit

/// Colors and fonts of the chat pane.
enum ChatTheme {
    nonisolated private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static let background = Theme.background
    /// Brighter than code: prose is read in longer stretches.
    nonisolated static let text = rgb(0xD6D8DD)
    nonisolated static let strongText = rgb(0xFFFFFF)
    nonisolated static let secondaryText = rgb(0x9196A0)
    // Opaque: a translucent fill makes the layer commit rasterize on the CPU, about 50 ms for one bubble.
    nonisolated static let bubble = rgb(0x212228)
    static let error = rgb(0xE06C75)
    static let succeeded = rgb(0x6AAB73)
    static let cardBackground = rgb(0x17181C)
    static let cardBorder = rgb(0x2E3037)
    static let inputBackground = Theme.raised
    static let separator = Theme.separator
    nonisolated static let codeBackground = rgb(0x15161A)
    nonisolated static let codeBorder = rgb(0x34363C)
    /// A name or a path within a sentence.
    nonisolated static let inlineCode = rgb(0xF2A38F)
    nonisolated static let inlineCodeBackground = rgb(0x2B2A2C)
    nonisolated static let inlineCodeBorder = rgb(0x3F3C3E)
    nonisolated static let added = rgb(0x7CC386)
    nonisolated static let removed = rgb(0xEC8089)
    nonisolated static let link = rgb(0x589DF6)
    nonisolated static let quoteBar = rgb(0x4A4D54)

    nonisolated static let bodySize: CGFloat = 14
    nonisolated static let smallSize: CGFloat = 13

    // Computed, as NSFont is not Sendable: the markdown renderer also runs off the main thread.
    nonisolated static var body: NSFont { NSFont.systemFont(ofSize: bodySize) }
    nonisolated static var small: NSFont { NSFont.systemFont(ofSize: smallSize) }
    static let smallBold = NSFont.systemFont(ofSize: smallSize, weight: .semibold)
    static let title = NSFont.systemFont(ofSize: bodySize, weight: .semibold)

    nonisolated static func heading(_ level: Int) -> NSFont {
        NSFont.systemFont(ofSize: level == 1 ? 20 : level == 2 ? 17 : level == 3 ? 15 : bodySize, weight: .semibold)
    }

    nonisolated static func code(_ size: CGFloat = 13) -> NSFont {
        NSFont(name: "JetBrainsMono-Regular", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Space between the pane's edge and the conversation.
    static let margin: CGFloat = 14
}
