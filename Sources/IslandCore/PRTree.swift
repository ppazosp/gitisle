import Foundation

/// Your PRs as branches off each repository's main line: each one forks when it was opened, and
/// a merged one joins back when it merged.
public enum PRTree {
  public struct Lane: Equatable, Sendable {
    public var pr: PullRequest
    /// The PR this one is stacked on, when that one is drawn too; it forks from that branch.
    public var parentID: String?
    /// When the branch starts: when the PR was opened, or its last activity in older snapshots.
    public var start: Date
    /// The number of the PR it's stacked on, when that one is drawn too.
    public var parentNumber: Int?
  }

  public struct Repo: Equatable, Sendable, Identifiable {
    public var repository: String
    public var lanes: [Lane]
    public var id: String { repository }
  }

  /// Each repository's PRs by `author`, in the order their branches are drawn under its main
  /// line: merged ones nearest, latest merge first, so they join main without crossing the
  /// others; then open ones, newest first, so a new branch never crosses an older one; each
  /// stacked PR right under the PR it sits on.
  public static func repos(
    _ sections: [RepoSection], links: [String: PRStacks.Link], author: String
  ) -> [Repo] {
    sections.compactMap { section in
      let mine = section.pullRequests.filter { $0.author == author }
      guard !mine.isEmpty else { return nil }
      let ids = Set(mine.map(\.id))
      func parent(_ pr: PullRequest) -> String? {
        guard pr.state == "OPEN", let id = links[pr.id]?.parent?.id, ids.contains(id) else {
          return nil
        }
        return id
      }
      func start(_ pr: PullRequest) -> Date { pr.createdAt ?? pr.updatedAt }
      func before(_ a: PullRequest, _ b: PullRequest) -> Bool {
        switch (a.mergedAt, b.mergedAt) {
        case (let left?, let right?): return left > right
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return (start(a), a.number) > (start(b), b.number)
        }
      }
      var lanes: [Lane] = []
      func place(_ pr: PullRequest) {
        let parentID = parent(pr)
        lanes.append(
          Lane(
            pr: pr, parentID: parentID, start: start(pr),
            parentNumber: mine.first { $0.id == parentID }?.number))
        for child in mine.filter({ parent($0) == pr.id }).sorted(by: before) { place(child) }
      }
      for root in mine.filter({ parent($0) == nil }).sorted(by: before) { place(root) }
      return Repo(repository: section.repository, lanes: lanes)
    }
  }
}
