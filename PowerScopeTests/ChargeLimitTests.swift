import XCTest

final class ChargeLimitTests: XCTestCase {
    // MARK: The file

    /// The policies in the shape powerd writes them.
    private func file(_ policies: [ChargeLimitFile.Policy], boot: String = "BOOT-1") throws -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.setClassName("ChargeCtrlPolicy", for: ChargeLimitFile.Policy.self)
        archiver.encode(NSMutableArray(array: policies), forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        return try PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": boot, "policies": archiver.encodedData],
                                                  format: .binary, options: 0)
    }

    private let manual95 = ChargeLimitFile.Policy(reason: "manualChargeLimit", percent: 95)
    private let hold80 = ChargeLimitFile.Policy(reason: "optimizedBatteryCharging", percent: 80)

    func testManualLimitWithOptimizedHold() throws {
        let limits = ChargeLimitFile.limits(in: try file([manual95, hold80]), bootSession: "boot-1")
        XCTAssertEqual(limits, ChargeLimits(manual: 95, optimizedHold: 80))
        XCTAssertEqual(limits.current, 80)
        XCTAssertTrue(limits.isOptimizedHold)
    }

    func testManualLimitAlone() throws {
        let limits = ChargeLimitFile.limits(in: try file([manual95]), bootSession: nil)
        XCTAssertEqual(limits.current, 95)
        XCTAssertFalse(limits.isOptimizedHold)
    }

    func testPoliciesNotInForceAreIgnored() throws {
        let ended = ChargeLimitFile.Policy(reason: "manualChargeLimit", percent: 80, terminated: true)
        let off = ChargeLimitFile.Policy(reason: "manualChargeLimit", percent: 100)
        let unknown = ChargeLimitFile.Policy(reason: "somethingNew", percent: 50)
        XCTAssertNil(ChargeLimitFile.limits(in: try file([ended, off, unknown]), bootSession: nil).current)
        XCTAssertNil(ChargeLimitFile.limits(in: try file([manual95]), bootSession: "ANOTHER-BOOT").current)
    }

    func testUnreadableFileMeansNoLimit() throws {
        XCTAssertNil(ChargeLimitFile.limits(in: Data("not a plist".utf8), bootSession: nil).current)
        let garbage = try PropertyListSerialization.data(fromPropertyList: ["policies": Data([1, 2, 3])], format: .binary, options: 0)
        XCTAssertNil(ChargeLimitFile.limits(in: garbage, bootSession: nil).current)
    }

    // MARK: The state

    private func pluggedIn(at percent: Double, limits: ChargeLimits = ChargeLimits(), charged: Bool = false,
                           batteryW: Double = 0) -> PowerSnapshot {
        var s = PowerSnapshot()
        s.hasBattery = true
        s.externalConnected = true
        s.chargePercent = percent
        s.limits = limits
        s.fullyCharged = charged
        s.batteryW = batteryW
        return s
    }

    func testChargedAtTheLimitIsNotFull() {
        let s = pluggedIn(at: 80, limits: ChargeLimits(manual: 80), charged: true)
        XCTAssertEqual(s.state, .holding)
        XCTAssertTrue(s.isHoldingAtLimit)
        // Even when the limit can't be read.
        XCTAssertEqual(pluggedIn(at: 80, charged: true).state, .holding)
    }

    func testTrickleAtTheLimitIsStillHolding() {
        let limits = ChargeLimits(manual: 95, optimizedHold: 80)
        XCTAssertTrue(pluggedIn(at: 80, limits: limits, batteryW: 0.7).isHoldingAtLimit)
        XCTAssertTrue(pluggedIn(at: 80, limits: limits, batteryW: -0.7).isHoldingAtLimit)
        XCTAssertEqual(pluggedIn(at: 60, limits: limits, batteryW: 0.7).state, .charging)
        XCTAssertEqual(pluggedIn(at: 80, limits: limits, batteryW: -9).state, .drainingOnAdapter)
    }

    func testFullWithoutALimit() {
        XCTAssertEqual(pluggedIn(at: 97, charged: true).state, .full)
        XCTAssertEqual(pluggedIn(at: 100).state, .full)
    }

    func testDrainingDownToTheLimit() {
        let limits = ChargeLimits(manual: 95, optimizedHold: 80)
        XCTAssertTrue(pluggedIn(at: 92, limits: limits, batteryW: -14).isDrainingToLimit)
        // Below the limit, a drain means the adapter really can't keep up.
        XCTAssertFalse(pluggedIn(at: 60, limits: limits, batteryW: -14).isDrainingToLimit)
    }

    func testChargedPastTheLimit() {
        let s = pluggedIn(at: 100, limits: ChargeLimits(manual: 80))
        XCTAssertEqual(s.state, .full)
        XCTAssertTrue(s.isPastManualLimit)
        XCTAssertFalse(pluggedIn(at: 80, limits: ChargeLimits(manual: 80)).isPastManualLimit)
    }

    func testHoldingFarBelowTheLimitIsNotTheLimit() {
        XCTAssertFalse(pluggedIn(at: 60, limits: ChargeLimits(manual: 80)).isHoldingAtLimit)
    }
}
