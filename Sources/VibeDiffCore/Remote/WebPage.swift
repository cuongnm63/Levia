import Foundation

/// The files of the page for a browser.
public enum WebPage {
    private static let files: [String: (type: String, bytes: [UInt8])] = [
        "/": ("text/html; charset=utf-8", PackageResources.remote_html),
        "/remote.css": ("text/css; charset=utf-8", PackageResources.remote_css),
        "/remote.js": ("text/javascript; charset=utf-8", PackageResources.remote_js),
        "/project.js": ("text/javascript; charset=utf-8", PackageResources.project_js),
        "/worker.js": ("text/javascript; charset=utf-8", PackageResources.worker_js),
        "/remote.png": ("image/png", PackageResources.remote_png),
        "/remote-512.png": ("image/png", PackageResources.remote_512_png),
    ]

    /// iOS gives an app on the Home Screen nothing of what Safari has, so the code for pairing goes along in its address.
    public static func manifest(code: String?) -> WebResponse {
        let code = code.flatMap { $0.count <= 20 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? $0 : nil }
        func icon(_ name: String, _ size: Int) -> JSONValue {
            .object(["src": .string(name), "sizes": .string("\(size)x\(size)"), "type": .string("image/png"), "purpose": .string("any maskable")])
        }
        return WebResponse(type: "application/manifest+json", (try? JSONEncoder().encode(JSONValue.object([
            "id": .string("/"), "name": .string("VibeDiff"), "short_name": .string("VibeDiff"), "start_url": .string(code.map { "/?pair=\($0)" } ?? "/"), "scope": .string("/"),
            "display": .string("standalone"), "background_color": .string("#0f1012"), "theme_color": .string("#0f1012"),
            "icons": .array([icon("/remote.png", 192), icon("/remote-512.png", 512)]),
        ]))) ?? Data())
    }

    public static func file(_ path: String) -> WebResponse? {
        files[path].map { WebResponse(type: $0.type, Data($0.bytes)) }
    }
}
