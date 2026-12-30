import AppKit
import VibeDiffCore

/// What a list shows in front of a name.
enum FileIcon: Equatable {
    case file(String)
    case folder(String, isOpen: Bool)
    /// The searches pass by it. Orange, as in WebStorm.
    case excluded(isOpen: Bool)
}

/// The icons of files and folders, each drawn once as a small bitmap when it is first needed.
enum FileIcons {
    static let size: CGFloat = 18
    private static let pack = FileIconPack()
    private static var images: [Int: NSImage] = [:]
    private static var numbers: [String: Int] = [:]
    private static let remembered = 5_000

    private static let excluded = [false, true].map { draw(pack.folder(in: excludedColor, isOpen: $0)) }
    private static let excludedColor = "#C77D55"

    static func image(_ icon: FileIcon) -> NSImage {
        if case .excluded(let isOpen) = icon { return excluded[isOpen ? 1 : 0] }
        let number = number(icon)
        if let known = images[number] { return known }
        let image = draw(pack.drawing(number))
        images[number] = image
        return image
    }

    /// An SVG image, for a page.
    static func drawing(_ number: Int) -> Data { number < 0 ? pack.folder(in: excludedColor, isOpen: number == -1) : pack.drawing(number) }

    /// The one after a folder's is the folder opened. An excluded one is not in the pack.
    static func number(_ icon: FileIcon) -> Int {
        if case .excluded(let isOpen) = icon { return isOpen ? -1 : -2 }
        let key = switch icon {
        case .file(let path): path
        case .folder(let path, let isOpen): path + (isOpen ? "//" : "/")
        case .excluded: ""
        }
        if let known = numbers[key] { return known }
        let number = switch icon {
        case .file(let path): pack.file(path)
        case .folder(let path, let isOpen): pack.folder(path, isOpen: isOpen)
        case .excluded: 0
        }
        if numbers.count >= remembered { numbers = [:] }
        numbers[key] = number
        return number
    }

    static func image(of path: String) -> NSImage { image(.file(path)) }

    private static func draw(_ drawing: Data) -> NSImage {
        let size = NSSize(width: size, height: size)
        let image = NSImage(size: size)
        if let drawing = bitmap(NSImage(data: drawing), size) { image.addRepresentation(drawing) }
        return image
    }

    private static func bitmap(_ image: NSImage?, _ size: NSSize) -> NSBitmapImageRep? {
        let scale = 2
        guard let image, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        return rep
    }
}
