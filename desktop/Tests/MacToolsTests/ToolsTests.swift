import Foundation
import Testing
@testable import MacTools

@Test @MainActor func awakeTimerFollowsNavigationAndReleasesExactlyOnce() async throws {
    var active = 0
    let awake = AwakeTimer {
        active += 1
        return { active -= 1 }
    }
    awake.start(seconds: 0)
    #expect(awake.until == nil && active == 0)
    awake.start(seconds: 2)
    #expect(awake.until != nil && active == 1)
    awake.start(seconds: 1)
    #expect(active == 1)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(awake.until == nil && active == 0)
    awake.start(seconds: 60)
    awake.stop()
    awake.stop()
    #expect(awake.until == nil && active == 0)
}

@Test func fileResultsSupportGroupCountsWithoutLeakingOutsideTheFolder() throws {
    let data = Data(#"{"scanned":3,"skipped":0,"limited":false,"bytes":42,"total":1,"groups":[{"paths":["/tmp/Documents/foo.txt","/tmp/Documents/other/bar.txt"],"size":42,"count":2}]}"#.utf8)
    let result = try JSONDecoder().decode(FileSearchResult.self, from: data)
    let root = URL(fileURLWithPath: "/tmp/Documents", isDirectory: true)
    let matches = try #require(result.groups.first)
    #expect(matches.paths.count == 2 && matches.size == 42)
    #expect(result.isValid(in: root, mode: .duplicates))
    #expect(!result.isValid(in: root, mode: .large))
    #expect(!result.isValid(in: URL(fileURLWithPath: "/tmp/Doc"), mode: .duplicates))
    #expect(!result.isValid(in: URL(fileURLWithPath: "/tmp/Documents/other"), mode: .duplicates))
}
