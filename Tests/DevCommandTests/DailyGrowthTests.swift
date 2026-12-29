import XCTest
@testable import DevCommand

final class DailyGrowthTests: XCTestCase {
    func testPreferencesKeepDailyBudgetAndScanCompleteness() throws {
        let json = Data(#"{"low":75,"critical":15,"budget":90,"dependencyDays":7,"mergedDays":3,"interval":0,"automatic":false,"notifications":false,"dailyGrowthGB":8}"#.utf8)
        let policy = try JSONDecoder().decode(StoragePolicy.self, from: json)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any]
        XCTAssertEqual(saved?["dailyGrowthGB"] as? Int, 8)
        let sample = try JSONDecoder().decode(StorageSample.self, from: Data(#"{"date":100,"worktrees":17,"caches":9,"complete":false}"#.utf8))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sample)) as? [String: Any]
        XCTAssertEqual(encoded?["complete"] as? Bool, false)
    }

    func testLegacyPolicyAndHistoryDecode() throws {
        let json = Data(#"{"low":75,"critical":15,"budget":90,"dependencyDays":7,"mergedDays":3,"interval":0,"automatic":false,"notifications":false}"#.utf8)
        let policy = try JSONDecoder().decode(StoragePolicy.self, from: json)
        XCTAssertEqual(policy.low, 75)
        XCTAssertEqual(policy.dailyLimitGB, 5)
        let old = try JSONDecoder().decode(StorageSample.self, from: Data(#"{"date":100,"worktrees":17,"caches":9}"#.utf8))
        XCTAssertNil(old.complete)
        XCTAssertNil(StorageSample.dailyGrowth([old]))
    }

    func testGrowthRequiresCompleteComparableRecentMeasurements() {
        func sample(_ bytes: Int64, _ age: TimeInterval = 0, complete: Bool = true, root: String = "dev") -> StorageSample {
            StorageSample(date: Date(timeIntervalSince1970: 100_000 - age), free: nil,
                          worktrees: bytes, caches: 0, complete: complete, scope: StorageSample.scopeID([root]))
        }
        let growth = StorageSample.dailyGrowth
        XCTAssertNil(growth([sample(50)]))
        XCTAssertNil(growth([sample(50), sample(20, 86_400, complete: false)]))
        XCTAssertNil(growth([sample(50, complete: false), sample(20, 86_400)]))
        XCTAssertNil(growth([sample(50), sample(20, 86_400, root: "elsewhere")]))
        XCTAssertNil(growth([sample(50), sample(20, 90_000)]))
        XCTAssertEqual(growth([sample(50), sample(40, 900), sample(20, 86_420), sample(5, 90_000)]), 30)
        XCTAssertEqual(growth([sample(50), sample(10, 30, complete: false), sample(60, 100)]), -10)
        XCTAssertEqual(StorageSample.scopeID(["a","b"]), StorageSample.scopeID(["b","a","b"]))
    }

    func testAlertsDoNotAuthorizePurge() {
        var policy = StoragePolicy()
        let gb: Int64 = 1_000_000_000
        XCTAssertNil(policy.alert(free: 200*gb, used: 20*gb, growth: 4*gb))
        XCTAssertEqual(policy.alert(free: 200*gb, used: 20*gb, growth: 5*gb), .growth)
        policy.dailyLimitGB = 7
        XCTAssertNil(policy.alert(free: 200*gb, used: 20*gb, growth: 5*gb))
        XCTAssertEqual(policy.alert(free: 2*gb, used: 20*gb, growth: 20*gb), .critical)
        XCTAssertFalse(policy.permitsScheduledPurge(free: 2*gb))
        policy.automatic = true
        XCTAssertFalse(policy.permitsScheduledPurge(free: 2*gb))
        policy.interval = 6
        XCTAssertFalse(policy.permitsScheduledPurge(free: nil))
        XCTAssertFalse(policy.permitsScheduledPurge(free: 40*gb))
        XCTAssertTrue(policy.permitsScheduledPurge(free: 39*gb))
        policy.automatic = false
        XCTAssertFalse(policy.permitsScheduledPurge(free: 39*gb))
    }
}
