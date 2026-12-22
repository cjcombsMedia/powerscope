import Foundation

/// Reads the charge limits macOS has in force, from the file its power daemon keeps them in.
///
/// Apple's call for this (`IOPSCopyBatteryLevelLimits`, what `pmset -g battlimit` prints) returns
/// nothing without a private Apple entitlement. The file is readable by everyone and holds the same
/// policies: the limit set in System Settings, and Optimized Charging's temporary hold. It's
/// undocumented, so anything unexpected in it reads as "no limit known", never as a wrong number.
/// Used only from the main thread, like PowerReader.
enum ChargeLimitReader {
    private static let file = URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist")
    private static var cached: (modified: Date, limits: ChargeLimits)?

    /// Called with every reading, so it only checks the file's date unless the file changed.
    static func read() -> ChargeLimits {
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else {
            cached = nil
            return ChargeLimits()
        }
        if let cached, cached.modified == modified { return cached.limits }
        let limits = (try? Data(contentsOf: file)).map { ChargeLimitFile.limits(in: $0, bootSession: bootSession) } ?? ChargeLimits()
        cached = (modified, limits)
        return limits
    }

    private static let bootSession: String? = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }()
}

/// Decodes the file. Apart from the reader so the tests can feed it their own.
enum ChargeLimitFile {
    /// `bootSession` is this boot's ID: policies left over from an earlier boot aren't in force.
    static func limits(in data: Data, bootSession: String?) -> ChargeLimits {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let archive = root["policies"] as? Data else { return ChargeLimits() }
        if let bootSession, let written = root["bootSessionUUID"] as? String,
           written.caseInsensitiveCompare(bootSession) != .orderedSame { return ChargeLimits() }

        var limits = ChargeLimits()
        for policy in policies(in: archive) where !policy.terminated && (1..<100).contains(policy.percent) {
            switch policy.reason {
            case "manualChargeLimit": limits.manual = min(limits.manual ?? 100, policy.percent)
            case "optimizedBatteryCharging": limits.optimizedHold = min(limits.optimizedHold ?? 100, policy.percent)
            default: break      // a reason we don't know: say nothing rather than guess
            }
        }
        return limits
    }

    /// The policies are a keyed archive of Apple's private ChargeCtrlPolicy class. `Policy` stands in
    /// for it and picks out the fields we need.
    private static func policies(in archive: Data) -> [Policy] {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: archive) else { return [] }
        defer { decoder.finishDecoding() }
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(Policy.self, forClassName: "ChargeCtrlPolicy")
        return decoder.decodeObject(of: [NSArray.self, Policy.self], forKey: NSKeyedArchiveRootObjectKey) as? [Policy] ?? []
    }

    @objc(PowerScopeChargePolicy)
    final class Policy: NSObject, NSSecureCoding {
        static let supportsSecureCoding = true
        let reason: String
        let percent: Int
        let terminated: Bool

        init(reason: String, percent: Int, terminated: Bool = false) {
            self.reason = reason
            self.percent = percent
            self.terminated = terminated
        }

        init?(coder: NSCoder) {
            reason = coder.decodeObject(of: NSString.self, forKey: "reason") as String? ?? ""
            percent = coder.decodeInteger(forKey: "soclimit")
            terminated = coder.decodeBool(forKey: "terminated")
        }

        func encode(with coder: NSCoder) {
            coder.encode(reason as NSString, forKey: "reason")
            coder.encode(percent, forKey: "soclimit")
            coder.encode(terminated, forKey: "terminated")
        }
    }
}
