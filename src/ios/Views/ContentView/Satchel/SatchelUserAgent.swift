import Foundation

/// What the browser tells sites it is: Safari on this device, at the version
/// this device really runs. A fixed, older version does not match what the
/// engine can do, and sign-in pages that compare the two turn the browser
/// away as "not secure".
enum SatchelUserAgent {
    private static let system = ProcessInfo.processInfo.operatingSystemVersion

    private static var version: String { "\(system.majorVersion).\(system.minorVersion)" }

    /// Safari stopped moving the system part of its name at 18.6.
    private static var systemPart: String {
        system.majorVersion >= 26 ? "18_6" : "\(system.majorVersion)_\(system.minorVersion)"
    }

    static let mobile = "Mozilla/5.0 (iPhone; CPU iPhone OS \(systemPart) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Mobile/15E148 Safari/604.1"

    static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"

    /// Put at the top of every script Satchel adds to pages: on an account
    /// sign-in page nothing of ours runs, so the page is exactly as the site
    /// made it. Sign-in pages check for a changed page, and a model's add-on
    /// has no business on one.
    static let signInGuard = "if (/^accounts[.](google|youtube)[.]/.test(location.hostname)) { return; }"
}
