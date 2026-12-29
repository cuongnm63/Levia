import AppKit
import VibeDiffCore

/// Every color and font of the code pane. The app is always dark.
enum Theme {
    nonisolated private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    nonisolated static let text = rgb(0xBCBEC4)
    // The colors of the frame are those of `remote.css`, so that the Mac and the phone look alike.
    static let background = rgb(0x0F1012)
    /// A field, or a quiet button.
    static let raised = rgb(0x17181C)
    static let pressed = rgb(0x212228)
    static let soft = rgb(0x9294A0)
    static let accent = rgb(0xFF8ABB)
    /// Below white text.
    static let fill = rgb(0xD6377C)
    static let fillHovered = rgb(0xE04A8B)
    /// The tab of the window that is chosen.
    static let track = rgb(0x4A2336)
    static let badge = rgb(0x3A3B46)
    /// The card of the account that is in use, and its edge: `fill` mixed into the background, as on the page.
    static let accountInUse = rgb(0x2F1623)
    static let accountInUseEdge = rgb(0x862752)
    static let asks = rgb(0xECC04F)
    static let onAsks = rgb(0x221A04)
    static let done = rgb(0x5FBF8A)
    static let addedCount = rgb(0x6FCF97)
    static let removedCount = rgb(0xFF7A6B)
    /// A thread within what a review says.
    static let threadCard = rgb(0x131417)
    /// Between the panes, and below their headers.
    static let hairline = rgb(0x25262C)
    /// Of the list with the keyboard; `pressed` in the others.
    static let rowSelection = rgb(0x2A2B33)
    /// What can be chosen in a sheet.
    static let field = rgb(0x17181C)
    static let fieldHovered = rgb(0x212228)
    static let fieldEdge = rgb(0x3A3B46)
    static let gutterText = rgb(0x6F737A)
    static let addedRow = rgb(0x233A2B)
    static let removedRow = rgb(0x432A2E)
    static let addedInline = rgb(0x155031)
    static let removedInline = rgb(0x7B2636)
    static let fillerRow = rgb(0x17181B)
    static let foldRow = rgb(0x1B1C20)
    /// Behind what a collapsed block shows; it has to stand out on every kind of row.
    static let collapsed = rgb(0x393B40)
    static let selection = rgb(0x2F4F86)
    /// Beside the lines of a whole file, as in WebStorm.
    static let addedBar = rgb(0x549159)
    static let changedBar = rgb(0x4F84E0)
    static let addedMark = rgb(0x6AAB73)
    static let removedMark = rgb(0xE06C75)
    static let inactiveSelection = rgb(0x3A3C41)
    static let changeBar = NSColor.controlAccentColor
    static let changeBarInactive = rgb(0x5C6067)
    static let separator = rgb(0x2E3037)

    /// The file colors of WebStorm's new interface (IntelliJ's `FILESTATUS_` values).
    static let modifiedFile = rgb(0x70AEFF)
    static let addedFile = rgb(0x73BD79)
    static let untrackedFile = rgb(0xE88F89)
    static let deletedFile = rgb(0x6F737A)
    static let conflictedFile = rgb(0xDE6A66)

    /// Matches of a search in the file. The edges carry the contrast: no single fill stands out on red, green and the selection.
    /// There is something to pull.
    static let news = rgb(0xF0A045)
    static let match = rgb(0x544312)
    static let matchEdge = rgb(0xC99A2E)
    static let currentMatch = rgb(0x653C08)
    static let currentMatchEdge = rgb(0xFFE9B0)
    static let commentMark = rgb(0x4C8DFF)
    static let link = rgb(0x70AEFF)
    /// The name of what nothing uses.
    static let unused = rgb(0x6F737A)
    /// Behind code in a list, below the pointer.
    static let hoveredCode = rgb(0x2F3238)
    static let caretRow = rgb(0x191A1E)
    static let markedLine = rgb(0x3B3620)

    nonisolated static let keyword = rgb(0xCF8E6D)
    nonisolated static let string = rgb(0x6CAD75)
    nonisolated static let number = rgb(0x2CAEBA)
    nonisolated static let comment = rgb(0x8E929A)
    nonisolated static let function = rgb(0x56A8F5)
    nonisolated static let type = rgb(0x2FBAA3)
    nonisolated static let property = rgb(0xCB86C0)
    nonisolated static let tag = rgb(0xD5B778)
    nonisolated static let attribute = rgb(0xBABABA)

    /// The color of a syntax token; nil for the kinds that use the normal text color.
    nonisolated static func color(for kind: TokenKind) -> NSColor? {
        switch kind {
        case .keyword: keyword
        case .string: string
        case .number: number
        case .comment: comment
        case .function: function
        case .type: type
        case .property, .constant: property
        case .tag: tag
        case .attribute: attribute
        case .variable, .operator, .punctuation: nil
        }
    }

    static let fontSize: CGFloat = 14
    static let lineHeight: CGFloat = 21

    static func codeFont() -> NSFont {
        NSFont(name: "JetBrainsMono-Regular", size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
}
