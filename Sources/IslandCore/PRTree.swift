import Foundation

/// Your PRs as a commit graph, as GitLens draws one: a row per PR, newest first, on a line for
/// each repository's main branch. A merged PR is a dot on main, at its merge. An open PR is a dot
/// on a line of its own, which runs down from it to where the PR was opened and branches off main
/// there, or off the PR it's stacked on. A line's column is freed below where it branches off, for
/// another PR's line further down.
public enum PRTree {
  public struct Row: Equatable, Sendable {
    public var pr: PullRequest
    /// The column the PR's dot sits in: 0 is main.
    public var lane: Int
    /// Where an open PR's line branches off, in rows from the top; nil for a merged PR.
    public var fork: Fork?
  }

  public struct Fork: Equatable, Sendable {
    /// Rows from the top, between rows when the PR was opened between theirs. At the row count
    /// or more, it branched off before the oldest row shown.
    public var position: Double
    /// The column it branches off: main, or the PR it's stacked on.
    public var lane: Int
    /// The number of the PR it's stacked on.
    public var parentNumber: Int?
  }

  public struct Repo: Equatable, Sendable, Identifiable {
    public var repository: String
    public var rows: [Row]
    /// Columns in use, main included.
    public var lanes: Int
    /// Merged PRs left out past the latest few.
    public var hiddenMerged = 0
    public var id: String { repository }
  }

  /// When a PR's row sits: its merge, or an open PR's latest activity.
  public static func time(_ pr: PullRequest) -> Date {
    pr.mergedAt ?? max(pr.updatedAt, pr.createdAt ?? pr.updatedAt)
  }

  /// Each repository's PRs by `author`, as graph rows: every open one, and the latest
  /// `mergedLimit` merged ones unless the repository is in `showAllMerged`.
  public static func repos(
    _ sections: [RepoSection], links: [String: PRStacks.Link], author: String,
    mergedLimit: Int = .max, showAllMerged: Set<String> = []
  ) -> [Repo] {
    sections.compactMap { section in
      let mine = section.pullRequests.filter { $0.author == author }
      guard !mine.isEmpty else { return nil }
      let merged = mine.filter { $0.mergedAt != nil }.sorted { time($0) > time($1) }
      let limit = showAllMerged.contains(section.repository) ? merged.count : mergedLimit
      let shown = mine.filter { $0.mergedAt == nil } + merged.prefix(limit)
      var repo = graph(shown, links: links, repository: section.repository)
      repo.hiddenMerged = max(0, merged.count - limit)
      return repo
    }
  }

  static func graph(_ prs: [PullRequest], links: [String: PRStacks.Link], repository: String)
    -> Repo
  {
    let sorted = prs.sorted { (time($0), $0.number) > (time($1), $1.number) }
    let times = sorted.map(time)
    let index = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) })
    var rows = sorted.map { Row(pr: $0, lane: 0, fork: nil) }

    /// Where a moment falls among the rows, newest at 0.
    func position(_ date: Date) -> Double {
      guard let first = times.first, date < first else { return 0 }
      for row in 0..<(times.count - 1) where times[row + 1] <= date {
        let span = times[row].timeIntervalSince(times[row + 1])
        return Double(row) + (span > 0 ? times[row].timeIntervalSince(date) / span : 0)
      }
      return Double(times.count)
    }

    // Open PRs take columns; a stacked PR after the one it's built on, which its line joins.
    let open = sorted.filter { $0.mergedAt == nil && $0.state == "OPEN" }
      .sorted {
        (links[$0.id]?.depth ?? 0, index[$0.id] ?? 0) < (
          links[$1.id]?.depth ?? 0, index[$1.id] ?? 0
        )
      }
    var taken: [(lane: Int, from: Double, to: Double)] = []
    for pr in open {
      guard let row = index[pr.id] else { continue }
      var fork = max(position(pr.createdAt ?? pr.updatedAt), Double(row) + 0.6)
      var forkLane = 0
      var parentNumber: Int?
      if let parent = links[pr.id]?.parent, let parentRow = index[parent.id],
        let parentFork = rows[parentRow].fork
      {
        // It branches off its parent's line, which runs from the parent's dot to its own fork.
        fork = min(max(fork, Double(parentRow)), parentFork.position - 0.3)
        forkLane = rows[parentRow].lane
        parentNumber = parent.number
      }
      let from = Double(row) - 0.4
      let to = fork + 0.4
      var lane = 1
      while taken.contains(where: { $0.lane == lane && $0.from < to && from < $0.to }) {
        lane += 1
      }
      taken.append((lane, from, to))
      rows[row].lane = lane
      rows[row].fork = Fork(position: fork, lane: forkLane, parentNumber: parentNumber)
    }
    let lanes = (rows.map(\.lane).max() ?? 0) + 1
    return Repo(repository: repository, rows: rows, lanes: lanes)
  }
}
