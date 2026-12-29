import ServiceManagement
import XCTest
@testable import DevCommand

final class LoginItemTests: XCTestCase {
    func testOnlyConfirmedRegistrationShowsOn() {
        let on = LoginItem.State(status: .enabled, requested: true)
        let off = LoginItem.State(status: .notRegistered, requested: false)
        XCTAssertTrue(on.isEnabled)
        XCTAssertFalse(off.isEnabled)
        for state in [on, off] {
            XCTAssertTrue(state.canToggle)
            XCTAssertFalse(state.needsApproval)
            XCTAssertNil(state.message)
        }
    }

    func testApprovalRequiresSystemSettingsUntilMacOSConfirms() {
        for request in [true, nil] {
            let pending = LoginItem.State(status: .requiresApproval, requested: request)
            XCTAssertFalse(pending.isEnabled)
            XCTAssertFalse(pending.canToggle)
            XCTAssertTrue(pending.needsApproval)
            XCTAssertNotNil(pending.message)
        }
        let refreshed = LoginItem.State(status: .enabled)
        XCTAssertTrue(refreshed.isEnabled)
        XCTAssertFalse(refreshed.needsApproval)
        XCTAssertNil(refreshed.message)
    }

    func testFailedChangesShowActualStateAndAllowRetry() {
        let failedStart = LoginItem.State(status: .notRegistered, requested: true)
        let failedStop = LoginItem.State(status: .enabled, requested: false)
        XCTAssertFalse(failedStart.isEnabled)
        XCTAssertTrue(failedStop.isEnabled)
        for state in [failedStart, failedStop] {
            XCTAssertTrue(state.canToggle)
            XCTAssertFalse(state.needsApproval)
            XCTAssertNotNil(state.message)
        }
        XCTAssertNil(LoginItem.State(status: .notRegistered).message)
    }

    func testUnbundledBuildAndMissingServiceExplainWhySwitchIsUnavailable() {
        for state in [LoginItem.State(status: nil), LoginItem.State(status: .notFound)] {
            XCTAssertFalse(state.isEnabled)
            XCTAssertFalse(state.canToggle)
            XCTAssertFalse(state.needsApproval)
            XCTAssertNotNil(state.message)
        }
    }
}
