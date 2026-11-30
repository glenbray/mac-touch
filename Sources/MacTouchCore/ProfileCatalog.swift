import Foundation

public enum ProfileError: Error { case duplicateDevice, invalidAxis, invalidContacts }

/// Files are data only; adding a device does not require a compiled registration.
public struct ProfileCatalog {
    public let profiles: [DeviceProfile]
    public init(directory: URL) throws {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var identities = Set<String>(), loaded: [DeviceProfile] = []
        for url in urls {
            let profile = try DeviceProfile.load(from: url)
            guard profile.maximumContacts > 0 else { throw ProfileError.invalidContacts }
            for axis in [profile.xAxis, profile.yAxis].compactMap({ $0 }) where axis.minimum >= axis.maximum { throw ProfileError.invalidAxis }
            guard identities.insert("\(profile.vendorID):\(profile.productID)").inserted else { throw ProfileError.duplicateDevice }
            loaded.append(profile)
        }
        profiles = loaded
    }
    public func match(vendorID: Int, productID: Int) -> DeviceProfile? {
        profiles.first { $0.vendorID == vendorID && $0.productID == productID }
    }
}
