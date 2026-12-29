import XCTest
@testable import DevCommand

final class FailClosedTests: XCTestCase {
    func testWatchdogAfterSuccessfulExitRejectsIncompleteOutput() async {
        let result = await withCheckedContinuation { continuation in
            let run = ShellRun(continuation, outHandle: Pipe().fileHandleForReading,
                               errHandle: Pipe().fileHandleForReading)
            run.appendOut(Data("partial".utf8))
            run.markTerminated(0)
            run.markErrEOF()
            run.forceFinish() // stdout never reached EOF
        }
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.stdout, "partial")
    }

    func testGracefulExitAfterDeadlineStillFails() async {
        let result = await withCheckedContinuation { continuation in
            let run = ShellRun(continuation, outHandle: Pipe().fileHandleForReading,
                               errHandle: Pipe().fileHandleForReading)
            run.markTimedOut()
            run.markOutEOF()
            run.markErrEOF()
            run.markTerminated(0)
        }
        XCTAssertFalse(result.ok)
    }

    func testEmptyOrUnverifiedInstallCannotBeTrimmed() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("package.json"))
        for packages in [
            #"{}"#,
            #"{"":{"version":"1.0.0"}}"#,
            #"{"node_modules/one":{"version":"1.0.0"}}"#,
            #"{"node_modules/one":{"version":"1.0.0","integrity":""}}"#,
            #"{"other/one":{"version":"1.0.0","integrity":"sha512-nonempty"}}"#,
            #"{"node_modules/../one":{"version":"1.0.0","integrity":"sha512-nonempty"}}"#
        ] {
            for file in ["package-lock.json","node_modules/.package-lock.json"] {
                try Data("{\"lockfileVersion\":3,\"packages\":\(packages)}".utf8)
                    .write(to: root.appendingPathComponent(file))
            }
            XCTAssertNil(StorageSafety.fingerprint(root.path), packages)
        }
    }
}
