import Foundation
import Testing

@testable import IslandCore

struct PRTreeTests {
  private let url = URL(string: "https://github.com/o/r/pull/1")!
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func pr(
    _ number: Int, hoursAgo: Double, merged: Double? = nil, author: String = "me",
    base: String = "main"
  ) -> PullRequest {
    var pr = PullRequest(
      id: "PR_\(number)", number: number, repository: "o/r", title: "PR \(number)", url: url,
      state: merged == nil ? "OPEN" : "MERGED", updatedAt: now, author: author,
      createdAt: now.addingTimeInterval(-hoursAgo * 3600))
    pr.mergedAt = merged.map { now.addingTimeInterval(-$0 * 3600) }
    pr.headRefName = "branch-\(number)"
    pr.baseRefName = base
    return pr
  }

  @Test func openBranchesNewestFirstMergedApartAndOnlyYours() {
    let prs = [
      pr(1, hoursAgo: 90, merged: 30), pr(2, hoursAgo: 50, merged: 3), pr(3, hoursAgo: 20),
      pr(4, hoursAgo: 5), pr(5, hoursAgo: 10, author: "teammate"),
    ]
    let repos = PRTree.repos(
      [RepoSection(repository: "o/r", pullRequests: prs)], links: PRStacks.links(prs), author: "me")
    #expect(repos.map(\.repository) == ["o/r"])
    // Open branches newest first; merged PRs apart, oldest merge first; a teammate's left out.
    #expect(repos[0].lanes.map(\.pr.number) == [4, 3])
    #expect(repos[0].merged.map(\.number) == [1, 2])
  }

  @Test func aStackedPRSitsRightUnderTheOneItIsBuiltOn() {
    let bottom = pr(10, hoursAgo: 40)
    let top = pr(11, hoursAgo: 30, base: "branch-10")
    let other = pr(12, hoursAgo: 35)
    let prs = [bottom, top, other]
    let repos = PRTree.repos(
      [RepoSection(repository: "o/r", pullRequests: prs)], links: PRStacks.links(prs), author: "me")
    let lanes = repos[0].lanes
    #expect(lanes.map(\.pr.number) == [12, 10, 11])
    #expect(lanes.last?.parentID == "PR_10")
    #expect(lanes.last?.parentNumber == 10)
  }

  @Test func aRepositoryWithNoneOfYoursIsLeftOut() {
    let prs = [pr(1, hoursAgo: 2, author: "teammate")]
    #expect(
      PRTree.repos(
        [RepoSection(repository: "o/r", pullRequests: prs)], links: [:], author: "me"
      ).isEmpty)
  }

  @Test func aRepositoryWithOnlyMergedPRsStillShows() {
    let prs = [pr(1, hoursAgo: 9, merged: 2)]
    let repos = PRTree.repos(
      [RepoSection(repository: "o/r", pullRequests: prs)], links: [:], author: "me")
    #expect(repos.first?.lanes.isEmpty == true)
    #expect(repos.first?.merged.map(\.number) == [1])
  }
}
