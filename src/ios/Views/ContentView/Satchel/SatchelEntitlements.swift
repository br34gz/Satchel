//
//  SatchelEntitlements.swift
//  Satchel
//
//  What this build is actually allowed to do. A sideloaded copy is re-signed
//  with the user's own certificate, and the iCloud container and App Group
//  that upstream OpenMinis uses belong to another team, so they are usually
//  missing. Touching CloudKit without its entitlement raises an Objective-C
//  exception that takes the app down, so the sync engines ask here first.
//

import Foundation

enum SatchelEntitlements {
    /// The entitlements listed in the embedded provisioning profile, or nil
    /// when the bundle has none (App Store builds, some sideload methods).
    private static let profileEntitlements: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // The profile is a signed blob with an XML plist inside it.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)) else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }
        return plist["Entitlements"] as? [String: Any]
    }()

    /// Whether CloudKit can be used with `containerIdentifier`.
    ///
    /// True only when the profile both grants CloudKit and names the
    /// container. With no readable profile the answer is false: Satchel is
    /// distributed for sideloading, where assuming yes is what crashes.
    static func hasCloudKit(containerIdentifier: String) -> Bool {
        guard let ent = profileEntitlements else { return false }
        let containers = (ent["com.apple.developer.icloud-container-identifiers"] as? [String]) ?? []
        guard containers.contains(containerIdentifier) || containers.contains("*") else { return false }
        if let services = ent["com.apple.developer.icloud-services"] as? [String] {
            return services.contains("CloudKit") || services.contains("*")
        }
        if let services = ent["com.apple.developer.icloud-services"] as? String {
            return services == "*" || services == "CloudKit"
        }
        return false
    }

    /// The container upstream's sync code is written against.
    static let cloudKitContainerIdentifier = "iCloud.com.br34gz.satchel"

    static var hasCloudSync: Bool { hasCloudKit(containerIdentifier: cloudKitContainerIdentifier) }
}
