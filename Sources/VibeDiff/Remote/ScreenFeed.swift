import Foundation
import SwiftTerm
import VibeDiffCore

/// What a browser has to draw to show a terminal: the rows that changed since the last time.
nonisolated struct ScreenFeed {
    /// Rows above the screen that a browser gets at first.
    static let history = 1000

    private var size: TerminalDimensions?
    private var kind: Terminal.BufferKind?
    private var top = 0
    /// Of the rows that can still change.
    private var sent: [Int: [JSONValue]] = [:]
    private var cursor: [Int] = []

    /// nil when nothing changed.
    mutating func next(_ view: TerminalView) -> JSONValue? {
        var isNew = size == nil
        guard var screen = view.terminalContentSnapshot(region: isNew ? .history(maximumScrollbackRows: Self.history) : .rows(top..<Int.max)) else { return nil }
        // Another size breaks the lines anew, and a cleared history moves them.
        if !isNew, screen.dimensions != size || screen.bufferKind != kind || screen.liveTopRow < top || screen.capturedRange.lowerBound > top {
            isNew = true
            guard let whole = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: Self.history)) else { return nil }
            screen = whole
        }
        if isNew { sent = [:] }
        var changed: [JSONValue] = [], still: [Int: [JSONValue]] = [:]
        for row in screen.rows {
            let runs = Self.runs(row.cells, screen)
            if sent[row.absoluteRow] != runs { changed.append(.array([.number(Double(row.absoluteRow)), .array(runs)])) }
            if row.absoluteRow >= screen.liveTopRow { still[row.absoluteRow] = runs }
        }
        let place = [screen.cursorRow, screen.cursorColumn]
        guard isNew || !changed.isEmpty || place != cursor || screen.liveTopRow != top else { return nil }
        (size, kind, top, sent, cursor) = (screen.dimensions, screen.bufferKind, screen.liveTopRow, still, place)
        var message: [String: JSONValue] = [
            "top": .number(Double(top)), "height": .number(Double(screen.dimensions.rows)), "width": .number(Double(screen.dimensions.cols)),
            "cursor": .array(place.map { .number(Double($0)) }), "rows": .array(changed),
        ]
        if isNew {
            message["new"] = .bool(true)
            message["color"] = screen.foregroundColor.map { .string(Self.hex($0)) }
            message["background"] = screen.backgroundColor.map { .string(Self.hex($0)) }
        }
        return .object(message)
    }

    /// Texts with one look each: a text alone, or with its color, background and style.
    private static func runs(_ cells: [TerminalCellSnapshot], _ screen: TerminalContentSnapshot) -> [JSONValue] {
        var runs: [JSONValue] = [], text = "", width = 0
        var look: (attribute: Attribute, isFixed: Bool)?
        func finish() {
            guard let look, !text.isEmpty else { return }
            let attribute = look.attribute, style = Int(attribute.style.rawValue) | (look.isFixed ? 256 : 0)
            let color = Self.color(attribute.fg, screen), background = Self.color(attribute.bg, screen)
            if color == nil, background == nil, style == 0 { runs.append(.string(text)) } else {
                runs.append(.array([.string(text), color.map(JSONValue.string) ?? .null, background.map(JSONValue.string) ?? .null, .number(Double(style)), .number(Double(width))]))
            }
        }
        let end = cells.lastIndex { !$0.isBlank && $0.text != " " || color($0.attribute.bg, screen) != nil || $0.attribute.style.contains(.inverse) }.map { $0 + 1 } ?? 0
        for cell in cells[..<end] where cell.width > 0 || !cell.isBlank {
            // A piece of a picture, which only the Mac draws.
            let isPicture = cell.text.unicodeScalars.first?.value == 0x10EEEE
            let shown = cell.isBlank || isPicture ? " " : cell.text
            // Letters from another font can be wider than the cell.
            let isFixed = cell.width != 1 || shown.unicodeScalars.contains { $0.value > 0x2000 }
            if look?.attribute != cell.attribute || look?.isFixed != isFixed || isFixed {
                finish()
                (text, width, look) = ("", 0, (cell.attribute, isFixed))
            }
            text += shown
            width += max(1, cell.width)
        }
        finish()
        return runs
    }

    private static func color(_ color: Attribute.Color, _ screen: TerminalContentSnapshot) -> String? {
        switch color {
        case .defaultColor, .defaultInvertedColor: nil
        case .trueColor(let red, let green, let blue): String(format: "#%02x%02x%02x", red, green, blue)
        case .ansi256(let code): screen.palette.indices.contains(Int(code)) ? hex(screen.palette[Int(code)]) : nil
        }
    }

    private static func hex(_ color: Color) -> String { String(format: "#%02x%02x%02x", color.red >> 8, color.green >> 8, color.blue >> 8) }
}
