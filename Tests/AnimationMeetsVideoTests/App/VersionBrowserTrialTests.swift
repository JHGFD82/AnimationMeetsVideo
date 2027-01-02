import Foundation
import Testing

/// Builds the trial of the system's version browser (docs/time-machine.md,
/// step 0) and lets it run by itself, for CI, which is the only Mac some
/// changes meet. Its report and pictures go to `build/test-logs`. Goes when
/// the trial does.
///
/// Run alone with `VERSION_TRIAL=1`, through `scripts/run-tests.sh` with
/// `STALL_SECONDS=300`: it takes the focus.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VERSION_TRIAL"] != nil))
struct VersionBrowserTrialTests {
    @Test func theTrialRunsByItself() async throws {
        let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let folder = here.appending(path: "build/test-logs/version-browser-trial", directoryHint: .isDirectory)
        let process = Process()
        process.executableURL = here.appending(path: "scripts/version-browser-trial/run.sh")
        process.arguments = ["--auto", folder.path]
        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        #expect(status == 0, "the trial ended with \(status)")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "report.txt").path))
    }
}
