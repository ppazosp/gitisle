import Foundation

/// Your PRs as branches off each repository's main line: each open one forks when it was opened.
/// Merged ones are kept apart, as points on main where they merged: short-lived and many, a row
/// each would bury the open ones under curves.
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
    /// Open PRs, each on its own branch.
    public var lanes: [Lane]
    /// Merged PRs, oldest merge first, so the latest is drawn on top.
    public var merged: [PullRequest] = []
    public var id: String { repository }
  }

  /// Each repository's PRs by `author`: open ones in the order their branches are drawn under
  /// its main line, newest first, so a new branch never crosses an older one, each stacked PR
  /// right under the PR it sits on; and merged ones apart.
  public static func repos(
    _ sections: [RepoSection], links: [String: PRStacks.Link], author: String
  ) -> [Repo] {
    sections.compactMap { section in
      let all = section.pullRequests.filter { $0.author == author }
      guard !all.isEmpty else { return nil }
      let mine = all.filter { $0.mergedAt == nil }
      let ids = Set(mine.map(\.id))
      func parent(_ pr: PullRequest) -> String? {
        guard pr.state == "OPEN", let id = links[pr.id]?.parent?.id, ids.contains(id) else {
          return nil
        }
        return id
      }
      func start(_ pr: PullRequest) -> Date { pr.createdAt ?? pr.updatedAt }
      func before(_ a: PullRequest, _ b: PullRequest) -> Bool {
        (start(a), a.number) > (start(b), b.number)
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
      let merged = all.compactMap { pr in pr.mergedAt.map { (pr, $0) } }
        .sorted { $0.1 < $1.1 }.map(\.0)
      return Repo(repository: section.repository, lanes: lanes, merged: merged)
    }
  }
}
