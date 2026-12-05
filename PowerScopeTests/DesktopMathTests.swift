import XCTest

final class PowerBreakdownTests: XCTestCase {
    func testRestIsWhatTheMeasuredPartsLeave() throws {
        let b = try XCTUnwrap(PowerBreakdown(total: 20, apps: 6, gpu: 1.5, devices: 2.5))
        XCTAssertEqual(b.parts.map(\.kind), [.apps, .gpu, .devices, .rest])
        XCTAssertEqual(b.parts.last?.watts ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(b.parts.reduce(0) { $0 + $1.watts }, 20, accuracy: 1e-9)
    }

    func testPartsThatOvershootAreScaledToFitTheTotal() throws {
        // Sensors refresh at different moments, so apps + GPU can briefly read above the whole Mac.
        let b = try XCTUnwrap(PowerBreakdown(total: 10, apps: 9, gpu: 3, devices: 0))
        XCTAssertEqual(b.parts.first { $0.kind == .apps }?.watts ?? -1, 7.5, accuracy: 1e-9)
        XCTAssertEqual(b.parts.first { $0.kind == .gpu }?.watts ?? -1, 2.5, accuracy: 1e-9)
        XCTAssertEqual(b.parts.first { $0.kind == .rest }?.watts ?? -1, 0, accuracy: 1e-9)
    }

    func testMissingReadingsAreLeftOutNotZeroed() throws {
        let b = try XCTUnwrap(PowerBreakdown(total: 15, apps: nil, gpu: nil, devices: 0))
        XCTAssertEqual(b.parts.map(\.kind), [.rest])
        XCTAssertEqual(b.fraction(of: b.parts[0]), 1, accuracy: 1e-9)
    }

    func testNoTotalMeansNoBreakdown() {
        XCTAssertNil(PowerBreakdown(total: nil, apps: 3, gpu: 1, devices: 0))
        XCTAssertNil(PowerBreakdown(total: 0, apps: 3, gpu: 1, devices: 0))
    }

    func testNegativeReadingsCountAsZero() throws {
        let b = try XCTUnwrap(PowerBreakdown(total: 10, apps: -1, gpu: 2, devices: 0))
        XCTAssertEqual(b.parts.first { $0.kind == .apps }?.watts ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(b.parts.first { $0.kind == .rest }?.watts ?? -1, 8, accuracy: 1e-9)
    }
}

final class EnergyCostTests: XCTestCase {
    func testProjectionFromAverageWatts() {
        let cost = EnergyCost(averageW: 25, pricePerKWh: 0.18)
        XCTAssertEqual(cost.kWhPerDay, 0.6, accuracy: 1e-9)
        XCTAssertEqual(cost.kWhPerMonth, 0.6 * 365.25 / 12, accuracy: 1e-9)
        XCTAssertEqual(cost.costPerMonth, 0.6 * 365.25 / 12 * 0.18, accuracy: 1e-9)
        XCTAssertEqual(cost.costPerYear, 0.6 * 365.25 * 0.18, accuracy: 1e-9)
    }

    func testAverageIsWeightedByTime() throws {
        let t0 = Date(timeIntervalSince1970: 1_000)
        // 10 W for 30 s, then a ramp to 30 W over 10 s: (10·30 + 20·10) / 40 = 12.5 W.
        let history = [
            PowerSample(date: t0, incomingW: nil, systemLoadW: 10),
            PowerSample(date: t0.addingTimeInterval(30), incomingW: nil, systemLoadW: 10),
            PowerSample(date: t0.addingTimeInterval(40), incomingW: nil, systemLoadW: 30),
        ]
        XCTAssertEqual(try XCTUnwrap(EnergyCost.averageWatts(history)), 12.5, accuracy: 1e-9)
    }

    func testAverageNeedsTwoReadings() {
        XCTAssertNil(EnergyCost.averageWatts([]))
        XCTAssertNil(EnergyCost.averageWatts([PowerSample(date: Date(), incomingW: nil, systemLoadW: 12)]))
        XCTAssertNil(EnergyCost.averageWatts([PowerSample(date: Date(), incomingW: 5, systemLoadW: nil),
                                              PowerSample(date: Date().addingTimeInterval(2), incomingW: 5, systemLoadW: nil)]))
    }
}

final class CPULoadMathTests: XCTestCase {
    func testBusyShareAcrossCores() throws {
        // Core 1: 30 busy of 100. Core 2: 70 busy of 100. Together 50%.
        let before: [[UInt32]] = [[100, 50, 1000, 0], [200, 100, 500, 10]]
        let after: [[UInt32]] = [[120, 60, 1070, 0], [250, 115, 530, 15]]
        XCTAssertEqual(try XCTUnwrap(CPULoadMath.load(previous: before, current: after)), 50, accuracy: 1e-9)
    }

    func testCounterRollover() throws {
        let before: [[UInt32]] = [[UInt32.max - 9, 0, 0, 0]]
        let after: [[UInt32]] = [[10, 0, 20, 0]]   // 20 user ticks across the wrap, 20 idle
        XCTAssertEqual(try XCTUnwrap(CPULoadMath.load(previous: before, current: after)), 50, accuracy: 1e-9)
    }

    func testNoTimePassedOrCoresChanged() {
        let a: [[UInt32]] = [[1, 2, 3, 4]]
        XCTAssertNil(CPULoadMath.load(previous: a, current: a))
        XCTAssertNil(CPULoadMath.load(previous: a, current: a + a))
    }
}

final class DesktopSnapshotTests: XCTestCase {
    func testDesktopOnlyAfterTheFirstReading() {
        var s = PowerSnapshot()
        XCTAssertFalse(s.isDesktop, "no reading yet: a laptop must not flash the desktop card")
        s.date = Date()
        XCTAssertTrue(s.isDesktop)
        s.hasBattery = true
        XCTAssertFalse(s.isDesktop)
    }

    func testThermalWords() {
        XCTAssertEqual(ThermalLevel(.nominal).word, "Cool")
        XCTAssertEqual(ThermalLevel(.fair).word, "Warm")
        XCTAssertEqual(ThermalLevel(.serious).word, "Hot")
        XCTAssertEqual(ThermalLevel(.critical).word, "Critical")
    }
}
