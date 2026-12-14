import Foundation

/// What this copy of the app was signed to do, read from the provisioning
/// profile a sideloading tool leaves in the bundle. An App Store or
/// TestFlight copy has no such file; then nothing is known and nothing is
/// ruled out. The profile says what the signing allows, which is the most
/// the app can have; a tool may still have signed it with less.
enum SatchelSigning {
    /// The profile's entitlements, or nil when there is no profile to read.
    static let entitlements: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let body = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: body, options: [], format: nil),
              let profile = plist as? [String: Any] else { return nil }
        return profile["Entitlements"] as? [String: Any]
    }()

    /// False only when the profile is known not to allow the app's iCloud
    /// container, in which case sync between devices can never start.
    static var allowsCloudSync: Bool {
        guard let entitlements else { return true }
        let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        let services = entitlements["com.apple.developer.icloud-services"]
        let hasCloudKit = (services as? [String])?.contains("CloudKit") ?? ((services as? String) == "*")
        return hasCloudKit && (containers.contains("iCloud.com.br34gz.satchel") || containers.contains("*"))
    }
}
