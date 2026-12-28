import AppKit
import VibeDiffCore

/// Every color and font of the code pane, for light and dark.
enum Theme {
    nonisolated private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(dark) : rgb(light)
        }
    }

    nonisolated private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    nonisolated static let text = dynamic(light: 0x1F2328, dark: 0xBCBEC4)
    // The colors of the frame are those of `remote.css`, so that the Mac and the phone look alike.
    static let background = dynamic(light: 0xFFFFFF, dark: 0x0F1012)
    /// A field, or a quiet button.
    static let raised = dynamic(light: 0xF4F4F7, dark: 0x17181C)
    static let pressed = dynamic(light: 0xE7E7ED, dark: 0x212228)
    static let soft = dynamic(light: 0x666874, dark: 0x9294A0)
    static let accent = dynamic(light: 0xC2246A, dark: 0xFF8ABB)
    /// Below white text.
    static let fill = dynamic(light: 0xD6377C, dark: 0xD6377C)
    static let fillHovered = dynamic(light: 0xC42D6E, dark: 0xE04A8B)
    /// The tab of the window that is chosen.
    static let track = dynamic(light: 0xF8D0E1, dark: 0x4A2336)
    static let badge = dynamic(light: 0xDCDCE4, dark: 0x3A3B46)
    static let asks = dynamic(light: 0x8A6200, dark: 0xECC04F)
    static let onAsks = dynamic(light: 0xFFFFFF, dark: 0x221A04)
    static let done = dynamic(light: 0x1C7F4D, dark: 0x5FBF8A)
    static let addedCount = dynamic(light: 0x067D17, dark: 0x6FCF97)
    static let removedCount = dynamic(light: 0xB3261E, dark: 0xFF7A6B)
    /// A thread within what a review says.
    static let threadCard = dynamic(light: 0xFFFFFF, dark: 0x131417)
    /// Between the panes, and below their headers.
    static let hairline = dynamic(light: 0xE6E6EB, dark: 0x25262C)
    /// Of the list with the keyboard; `pressed` in the others.
    static let rowSelection = dynamic(light: 0xDDDDE6, dark: 0x2A2B33)
    /// What can be chosen in a sheet.
    static let field = dynamic(light: 0xF7F7FA, dark: 0x17181C)
    static let fieldHovered = dynamic(light: 0xEDEDF2, dark: 0x212228)
    static let fieldEdge = dynamic(light: 0xCFCFD8, dark: 0x3A3B46)
    static let gutterText = dynamic(light: 0x9AA0A6, dark: 0x6F737A)
    static let addedRow = dynamic(light: 0xE3F4E6, dark: 0x233A2B)
    static let removedRow = dynamic(light: 0xFBE3E4, dark: 0x432A2E)
    static let addedInline = dynamic(light: 0xA6E0B3, dark: 0x155031)
    static let removedInline = dynamic(light: 0xFBBABF, dark: 0x7B2636)
    static let fillerRow = dynamic(light: 0xECEEF1, dark: 0x17181B)
    static let foldRow = dynamic(light: 0xF1F3F5, dark: 0x1B1C20)
    /// Behind what a collapsed block shows; it has to stand out on every kind of row.
    static let collapsed = dynamic(light: 0xE4E7EB, dark: 0x393B40)
    static let selection = dynamic(light: 0xB7D4F7, dark: 0x2F4F86)
    /// Beside the lines of a whole file, as in WebStorm.
    static let addedBar = dynamic(light: 0x4CA75B, dark: 0x549159)
    static let changedBar = dynamic(light: 0x3574F0, dark: 0x4F84E0)
    static let addedMark = dynamic(light: 0x1A7F37, dark: 0x6AAB73)
    static let removedMark = dynamic(light: 0xCF222E, dark: 0xE06C75)
    static let inactiveSelection = dynamic(light: 0xDADDE1, dark: 0x3A3C41)
    static let changeBar = NSColor.controlAccentColor
    static let changeBarInactive = dynamic(light: 0xA9AEB5, dark: 0x5C6067)
    static let separator = dynamic(light: 0xDADDE1, dark: 0x2E3037)

    /// The file colors of WebStorm's new interface (IntelliJ's `FILESTATUS_` values).
    static let modifiedFile = dynamic(light: 0x0033B3, dark: 0x70AEFF)
    static let addedFile = dynamic(light: 0x067D17, dark: 0x73BD79)
    static let untrackedFile = dynamic(light: 0xB23247, dark: 0xE88F89)
    static let deletedFile = dynamic(light: 0x6C707E, dark: 0x6F737A)
    static let conflictedFile = dynamic(light: 0xDE1B2E, dark: 0xDE6A66)

    /// Matches of a search in the file. The edges carry the contrast: no single fill stands out on red, green and the selection.
    /// There is something to pull.
    static let news = dynamic(light: 0xB25A00, dark: 0xF0A045)
    static let match = dynamic(light: 0xFFE48A, dark: 0x544312)
    static let matchEdge = dynamic(light: 0x8F6200, dark: 0xC99A2E)
    static let currentMatch = dynamic(light: 0xFFC266, dark: 0x653C08)
    static let currentMatchEdge = dynamic(light: 0x1F2328, dark: 0xFFE9B0)
    static let commentMark = dynamic(light: 0x2F6FDE, dark: 0x4C8DFF)
    static let link = dynamic(light: 0x0033B3, dark: 0x70AEFF)
    /// The name of what nothing uses.
    static let unused = dynamic(light: 0x8C8F96, dark: 0x6F737A)
    /// Behind code in a list, below the pointer.
    static let hoveredCode = dynamic(light: 0xE6EBF3, dark: 0x2F3238)
    static let caretRow = dynamic(light: 0xF3F6FC, dark: 0x191A1E)
    static let markedLine = dynamic(light: 0xFFF1BF, dark: 0x3B3620)

    nonisolated static let keyword = dynamic(light: 0x0033B3, dark: 0xCF8E6D)
    nonisolated static let string = dynamic(light: 0x067415, dark: 0x6CAD75)
    nonisolated static let number = dynamic(light: 0x1750EB, dark: 0x2CAEBA)
    nonisolated static let comment = dynamic(light: 0x707070, dark: 0x8E929A)
    nonisolated static let function = dynamic(light: 0x00627A, dark: 0x56A8F5)
    nonisolated static let type = dynamic(light: 0x006F6F, dark: 0x2FBAA3)
    nonisolated static let property = dynamic(light: 0x871094, dark: 0xCB86C0)
    nonisolated static let tag = dynamic(light: 0x0030B3, dark: 0xD5B778)
    nonisolated static let attribute = dynamic(light: 0x174AD4, dark: 0xBABABA)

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
