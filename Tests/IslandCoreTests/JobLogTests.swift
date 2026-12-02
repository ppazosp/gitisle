import Foundation
import Testing

@testable import IslandCore

struct JobLogTests {
  private let raw = """
    2026-12-02T09:01:40.0000000Z ##[group]Run swift test
    2026-12-02T09:01:40.0000001Z \u{1B}[36;1mswift test\u{1B}[0m
    2026-12-02T09:01:40.0000002Z env:
    2026-12-02T09:01:40.0000003Z   TOKEN: ***
    2026-12-02T09:01:40.0000004Z ##[endgroup]
    2026-12-02T09:01:41.0000000Z ✔ CacheTests.testWarmStart (0.012s)
    2026-12-02T09:01:41.0000001Z ✘ CacheTests.testExpiry (0.031s)
    2026-12-02T09:01:41.0000002Z Cache.swift:88: error: XCTAssertEqual failed
    2026-12-02T09:01:41.0000003Z 
    2026-12-02T09:01:41.0000004Z ##[error]Process completed with exit code 1.
    2026-12-02T09:01:42.0000000Z Post job cleanup.
    """

  @Test func aLogKeepsStepsAndOutputWithoutSetupOrMarkup() {
    let log = JobLog(raw: raw)
    #expect(
      log.lines == [
        .init("Run swift test", .step),
        .init("✔ CacheTests.testWarmStart (0.012s)"),
        .init("✘ CacheTests.testExpiry (0.031s)", .error),
        .init("Cache.swift:88: error: XCTAssertEqual failed", .error),
        .init("Process completed with exit code 1.", .error),
        .init("Post job cleanup."),
      ])
    // The failure points at the tool's error, not the runner's exit line.
    #expect(log.errorIndex == 3)
  }

  @Test func theTailEndsAtTheRunnersError() {
    let tail = JobLog(raw: raw).tail(3)
    #expect(
      tail.map(\.text) == [
        "✘ CacheTests.testExpiry (0.031s)", "Cache.swift:88: error: XCTAssertEqual failed",
        "Process completed with exit code 1.",
      ])
  }

  @Test func aLogWithoutErrorsEndsAtItsLastLine() {
    let log = JobLog(raw: "2026-12-02T09:01:40Z one\n2026-12-02T09:01:41Z two\n")
    #expect(log.errorIndex == nil)
    #expect(log.tail(5).map(\.text) == ["one", "two"])
    #expect(JobLog(raw: "").tail().isEmpty)
  }

  @Test func stepsThatPrintedNothingLeaveTheTail() {
    let log = JobLog(
      raw: """
        ##[group]Run supabase db push --dry-run
        ##[endgroup]
        Would push these migrations:
         • 20261201_turn_statuses.sql
        ##[group]Run set -euo pipefail
        ##[endgroup]
        ##[group]Run exit 1
        ##[endgroup]
        ##[error]Process completed with exit code 1.
        """)
    #expect(
      log.tail().map(\.text) == [
        "Run supabase db push --dry-run", "Would push these migrations:",
        " • 20261201_turn_statuses.sql", "Run exit 1", "Process completed with exit code 1.",
      ])
  }
}
