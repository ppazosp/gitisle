import Foundation
import Testing

@testable import IslandCore

struct PRTreeTests {
  private let url = URL(string: "https://github.com/o/r/pull/1")!
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// A PR opened `opened` hours ago, merged `merged` hours ago, or else last active `active`.
  private func pr(
    _ number: Int, opened: Double, merged: Double? = nil, active: Double = 0, base: String = "main"
  ) -> PullRequest {
    var pr = PullRequest(
      id: "PR_\(number)", number: number, repository: "o/r", title: "PR \(number)", url: url,
      state: merged == nil ? "OPEN" : "MERGED", updatedAt: now.addingTimeInterval(-active * 3600),
      createdAt: now.addingTimeInterval(-opened * 3600))
    pr.mergedAt = merged.map { now.addingTimeInterval(-$0 * 3600) }
    pr.headRefName = "branch-\(number)"
    pr.baseRefName = base
    return pr
  }

  private func graph(_ prs: [PullRequest]) -> PRTree.Graph {
    PRTree.graph(prs, links: PRStacks.links(prs))
  }

  @Test func mergedOnMainOpenOnTheirOwnLineInTheRowsOrder() throws {
    let repo = graph([
      pr(3, opened: 20, active: 1), pr(2, opened: 30, merged: 10), pr(1, opened: 50, merged: 40),
    ])
    #expect(repo.rows.map(\.pr.number) == [3, 2, 1])
    #expect(repo.rows.map(\.lane) == [1, 0, 0])
    #expect(repo.rows[1].fork == nil)
    // #3 was opened 20h ago, a third of the way from #2's merge (10h) to #1's (40h).
    let fork = try #require(repo.rows[0].fork)
    #expect(abs(fork.position - (1 + 10.0 / 30)) < 0.001)
    #expect(fork.lane == 0)
    #expect(repo.lanes == 2)
  }

  @Test func aLineFreesItsColumnBelowWhereItBranchedOff() {
    // #3 and #4 are open at once and need two columns.
    let repo = graph([
      pr(3, opened: 4, active: 1), pr(4, opened: 6, active: 2), pr(1, opened: 9, merged: 8),
      pr(2, opened: 40, merged: 30), pr(5, opened: 50, active: 35),
    ])
    // #5's dot sits below where #3 and #4 branched off, so it reuses column 1.
    #expect(repo.rows.map(\.lane) == [1, 2, 0, 0, 1])
    // Opened before the oldest row: it branches off below the graph.
    #expect(repo.rows[4].fork?.position == 5)
  }

  @Test func aStackedPRBranchesOffTheOneItIsBuiltOn() throws {
    let repo = graph([
      pr(11, opened: 20, active: 1, base: "branch-10"), pr(10, opened: 40, active: 3),
      pr(1, opened: 30, merged: 25),
    ])
    let fork = try #require(repo.rows[0].fork)
    #expect(fork.lane == repo.rows[1].lane)
    #expect(fork.parentNumber == 10)
    #expect(repo.rows[0].lane != repo.rows[1].lane)
  }
}
