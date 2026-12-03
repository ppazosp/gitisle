import IslandCore
import SwiftUI

/// Your PRs as a commit graph, as GitLens draws one: a compact row per PR, newest first, and on
/// the left, each repository's main branch as a grey line. A merged PR is a dot on main. An open
/// PR is a dot on a line of its own colour, which runs down to where the PR was opened and
/// branches off main there, or off the PR it's stacked on.
struct TreeView: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  let heightLimit: CGFloat
  /// Repositories showing all their merged PRs, not just the latest few.
  @State private var showAllMerged: Set<String> = []

  /// Merged PRs shown per repository until asked for more: open ones always show.
  private static let mergedLimit = 5

  var body: some View {
    let repos = PRTree.repos(
      store.repositories, links: store.stackLinks, author: store.github?.login ?? "",
      mergedLimit: Self.mergedLimit, showAllMerged: showAllMerged)
    let sections = Dictionary(
      uniqueKeysWithValues: store.repositories.map { ($0.repository, $0) })
    let rows = repos.reduce(0) { count, repo in
      count + 2 + (store.collapsedRepositories.contains(repo.id) ? 0 : repo.rows.count)
    }
    MeasuredColumn(
      fixedHeight: CGFloat(rows) * TreeMetrics.rowHeight >= heightLimit ? heightLimit : nil
    ) {
      VStack(alignment: .leading, spacing: 0) {
        if store.github != nil && repos.isEmpty {
          ActivityEmptyState(store: store)
        }
        ForEach(Array(repos.enumerated()), id: \.element.id) { index, repo in
          let collapsed = store.collapsedRepositories.contains(repo.id)
          if let section = sections[repo.id] {
            // The list's header: a click folds the repository away, here and in the list.
            RepositoryHeader(section: section, collapsed: collapsed, separated: index > 0) {
              withAnimation(Motion.snappy) { store.toggleCollapsed(repo.id) }
            }
          }
          if !collapsed {
            RepoGraph(repo: repo)
            if repo.hiddenMerged > 0 {
              MoreMergedRow(count: repo.hiddenMerged) {
                withAnimation(Motion.snappy) { _ = showAllMerged.insert(repo.id) }
              }
            }
          }
        }
      }
      .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 6)
    } onHeight: {
      contentHeight = $0
    }
    .animation(Motion.snappy, value: repos)
  }
}

/// One repository: its name, then its rows over the graph.
private struct RepoGraph: View {
  let repo: PRTree.Repo

  var body: some View {
    let graphWidth = TreeMetrics.graphWidth(lanes: repo.lanes)
    VStack(alignment: .leading, spacing: 0) {
      ZStack(alignment: .topLeading) {
        VStack(spacing: 0) {
          ForEach(repo.rows, id: \.pr.id) { row in
            GraphRow(row: row, graphWidth: graphWidth)
          }
        }
        // Over the rows' hover backgrounds; it only draws in its own column.
        GraphLines(repo: repo)
          .frame(width: graphWidth, height: CGFloat(repo.rows.count) * TreeMetrics.rowHeight)
          .allowsHitTesting(false)
      }
    }
    .padding(.bottom, 8)
  }
}

/// The graph's lines and dots for one repository.
private struct GraphLines: View {
  let repo: PRTree.Repo

  var body: some View {
    Canvas { context, size in
      let rows = repo.rows
      func y(_ position: Double) -> CGFloat {
        CGFloat(position) * TreeMetrics.rowHeight + TreeMetrics.rowHeight / 2
      }
      // Main, through every row, and on to the bottom when a branch left it below the last.
      let deepest = rows.compactMap(\.fork?.position).max() ?? 0
      let mainX = TreeMetrics.laneX(0)
      var main = Path()
      main.move(to: CGPoint(x: mainX, y: 0))
      main.addLine(
        to: CGPoint(
          x: mainX, y: deepest >= Double(rows.count - 1) ? size.height : y(Double(rows.count - 1))))
      context.stroke(main, with: .color(.white.opacity(0.28)), lineWidth: 2)
      // Each open PR's line, from its dot down to where it branched off.
      for (index, row) in rows.enumerated() {
        guard let fork = row.fork else { continue }
        let x = TreeMetrics.laneX(row.lane)
        let top = y(Double(index))
        var line = Path()
        line.move(to: CGPoint(x: x, y: top))
        if fork.position >= Double(rows.count) {
          // Opened before the oldest row: the line runs on off the bottom.
          line.addLine(to: CGPoint(x: x, y: size.height))
        } else {
          let bottom = y(fork.position)
          let toX = TreeMetrics.laneX(fork.lane)
          let bend = min(10, max(0, bottom - top - 4))
          line.addLine(to: CGPoint(x: x, y: bottom - bend))
          line.addCurve(
            to: CGPoint(x: toX, y: bottom), control1: CGPoint(x: x, y: bottom),
            control2: CGPoint(x: x, y: bottom))
        }
        context.stroke(
          line, with: .color(TreeMetrics.laneColor(row.lane)),
          style: StrokeStyle(
            lineWidth: 2, lineCap: .round, dash: row.pr.group == .draft ? [4, 3] : []))
      }
      // Dots last, over the lines: merged ones filled on main, open ones as rings.
      for (index, row) in rows.enumerated() {
        let center = CGPoint(x: TreeMetrics.laneX(row.lane), y: y(Double(index)))
        if row.fork == nil {
          context.fill(
            Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)),
            with: .color(row.pr.group == .merged ? Palette.merged : .white.opacity(0.4)))
        } else {
          let ring = Path(
            ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
          context.fill(ring, with: .color(.black))
          context.stroke(ring, with: .color(TreeMetrics.laneColor(row.lane)), lineWidth: 2.2)
        }
      }
    }
  }
}

/// A PR's row: its number and title, an open PR's checks and state, and how long ago. The row
/// opens the PR, and right-clicking it offers what the list's rows do.
private struct GraphRow: View {
  let row: PRTree.Row
  let graphWidth: CGFloat
  @State private var hovered = false
  @Environment(\.openPullRequest) private var open

  var body: some View {
    let pr = row.pr
    let isOpen = row.fork != nil
    Button {
      if NSEvent.modifierFlags.contains(.command) {
        NSWorkspace.shared.open(pr.url)
      } else {
        open(pr)
      }
    } label: {
      HStack(spacing: 8) {
        (Text(verbatim: "#\(pr.number) ").foregroundStyle(.white.opacity(0.4))
          + Text(pr.title).foregroundStyle(.white.opacity(isOpen ? 1 : 0.75))
          + Text(row.fork?.parentNumber.map { " · on #\($0)" } ?? "")
          .foregroundStyle(.white.opacity(0.4)))
          .font(.system(size: 12.5, weight: isOpen ? .medium : .regular)).lineLimit(1)
        Spacer(minLength: 8)
        if isOpen {
          HStack(spacing: 6) {
            CheckBadge(pr: pr)
            // Failed checks already say so in red; the state would only repeat it.
            if pr.status != .failed {
              Text(pr.stateLabel.text).foregroundStyle(pr.stateLabel.color)
            }
          }
          .font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize()
        }
        Text(Format.age(PRTree.time(pr))).font(.system(size: 11.5)).monospacedDigit()
          .foregroundStyle(.white.opacity(0.4)).frame(width: 30, alignment: .trailing)
      }
      .padding(.leading, graphWidth + 4).padding(.trailing, 8)
      .frame(height: TreeMetrics.rowHeight)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(.white.opacity(hovered ? 0.07 : 0))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle())
    .smoothHover($hovered)
    .hint("Open PR")
    .contextMenu { PRContextMenu(pr: pr) }
    .accessibilityLabel("\(pr.title), number \(pr.number), \(pr.stateLabel.text)")
  }
}

/// "Show 7 more merged" under a repository's latest merges.
private struct MoreMergedRow: View {
  let count: Int
  let reveal: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: reveal) {
      HStack(spacing: 6) {
        Text("Show \(count) more merged")
        GlyphView(glyph: .chevronDown, size: 10)
      }
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(.white.opacity(hovered ? 0.95 : 0.6))
      .frame(maxWidth: .infinity).frame(height: 26)
      .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hovered ? 0.06 : 0)))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .padding(.bottom, 6)
  }
}

/// The graph's sizes and colours: a column per line, main first, and each branch line in a
/// colour of its own, as GitLens gives them.
private enum TreeMetrics {
  static let rowHeight: CGFloat = 28
  static let laneSpacing: CGFloat = 14

  static func laneX(_ lane: Int) -> CGFloat { 10 + CGFloat(lane) * laneSpacing }
  static func graphWidth(lanes: Int) -> CGFloat { laneX(max(lanes, 1) - 1) + 12 }

  private static let colors: [Color] = [
    Color(red: 0.35, green: 0.65, blue: 1.0), Palette.open, Palette.attention,
    Color(red: 0.86, green: 0.38, blue: 0.64), Color(red: 0.22, green: 0.77, blue: 0.81),
  ]
  static func laneColor(_ lane: Int) -> Color { colors[(max(lane, 1) - 1) % colors.count] }
}
