import Foundation

/// The files of the page for a browser.
public enum WebPage {
    private static let files: [String: (type: String, bytes: [UInt8])] = [
        "/": ("text/html; charset=utf-8", PackageResources.remote_html),
        "/remote.css": ("text/css; charset=utf-8", PackageResources.remote_css),
        "/remote.js": ("text/javascript; charset=utf-8", PackageResources.remote_js),
        "/remote.webmanifest": ("application/manifest+json", PackageResources.remote_webmanifest),
        "/remote.png": ("image/png", PackageResources.remote_png),
    ]

    public static func file(_ path: String) -> WebResponse? {
        files[path].map { WebResponse(type: $0.type, Data($0.bytes)) }
    }
}
