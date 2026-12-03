import IslandCore
import SwiftUI

/// Your PRs as a tree: a main line for each repository, and a branch for each open PR that forks
/// off it when the PR was opened and runs to now. A stacked PR forks off the PR it sits on.
/// Merged PRs are dots on main where they merged, each with a faint arc back to when it opened;
/// hovering one says which. Time runs left to right over the activity window, up to now.
struct TreeView: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  let heightLimit: CGFloat
  @State private var width: CGFloat = 0
  @State private var hovered: String?
  /// The merged PR whose dot the pointer is on.
  @State private var hoveredMerge: String?
  @Environment(\.openPullRequest) private var open

  var body: some View {
    let repos = PRTree.repos(
      store.repositories, links: store.stackLinks, author: store.github?.login ?? "")
    let layout = Layout(repos: repos)
    MeasuredColumn(fixedHeight: layout.height >= heightLimit ? heightLimit : nil) {
      Group {
        if store.github != nil && repos.isEmpty {
          ActivityEmptyState(store: store)
        } else {
          tree(repos, layout: layout)
        }
      }
      .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
    } onHeight: {
      contentHeight = $0
    }
    .animation(Motion.snappy, value: repos)
  }

  /// Where each repository's main line and each branch sit, from the top.
  private struct Layout {
    var trunks: [String: CGFloat] = [:]
    var lanes: [String: CGFloat] = [:]
    var height: CGFloat = 0

    init(repos: [PRTree.Repo]) {
      var y = TreeMetrics.axisHeight
      for repo in repos {
        // Main runs low in its row, leaving room above it for the merged PRs' arcs.
        trunks[repo.repository] = y + TreeMetrics.repoHeight - 12
        y += TreeMetrics.repoHeight
        for lane in repo.lanes {
          // The title sits above the branch, which runs along the lower part of its row.
          lanes[lane.pr.id] = y + TreeMetrics.laneHeight - 12
          y += TreeMetrics.laneHeight
        }
        y += TreeMetrics.repoGap
      }
      height = y + 6
    }
  }

  private func tree(_ repos: [PRTree.Repo], layout: Layout) -> some View {
    let now = Date()
    let start = windowStart(repos, now: now)
    let left = TreeMetrics.leading
    let right = max(left + 200, width - TreeMetrics.trailing)
    func x(_ date: Date) -> CGFloat {
      let span = now.timeIntervalSince(start)
      guard span > 0 else { return right }
      let fraction = min(1, max(0, date.timeIntervalSince(start) / span))
      return left + (right - left) * fraction
    }
    return ZStack(alignment: .topLeading) {
      axis(start: start, now: now, x: x, height: layout.height)
      Canvas { context, _ in
        for repo in repos {
          guard let trunk = layout.trunks[repo.repository] else { continue }
          var main = Path()
          main.move(to: CGPoint(x: left - 8, y: trunk))
          main.addLine(to: CGPoint(x: right + 8, y: trunk))
          context.stroke(main, with: .color(.white.opacity(0.3)), lineWidth: 2.5)
        }
        // Every branch's black casing first, so a branch crossing another passes under it.
        let branches = repos.flatMap { repo in
          repo.lanes.compactMap { lane in
            branch(lane, in: repo, layout: layout, x: x, right: right).map { (lane, $0) }
          }
        }
        for (lane, path) in branches {
          context.stroke(
            path, with: .color(.black),
            style: StrokeStyle(lineWidth: width(lane) + 5, lineCap: .round))
        }
        for (lane, path) in branches {
          let color = lane.pr.group?.color ?? Palette.draft
          context.stroke(
            path, with: .color(color.opacity(opacity(lane))),
            style: StrokeStyle(
              lineWidth: width(lane), lineCap: .round,
              dash: lane.pr.group == .draft ? [6, 5] : []))
        }
        for repo in repos {
          for lane in repo.lanes {
            dots(lane, in: repo, layout: layout, x: x, right: right, context: &context)
          }
          if let trunk = layout.trunks[repo.repository] {
            merges(repo.merged, trunk: trunk, x: x, context: &context)
          }
        }
      }
      .allowsHitTesting(false)
      ForEach(repos) { repo in
        if let trunk = layout.trunks[repo.repository] {
          RepoLabel(repo: repo).frame(width: TreeMetrics.leading - 18, alignment: .leading)
            .position(x: (TreeMetrics.leading - 18) / 2, y: trunk)
        }
        ForEach(repo.lanes, id: \.pr.id) { lane in
          if let y = layout.lanes[lane.pr.id] {
            laneControls(lane, y: y, from: forkX(lane, x: x), right: right)
          }
        }
        if let trunk = layout.trunks[repo.repository] {
          ForEach(repo.merged) { pr in
            mergeControl(pr, at: CGPoint(x: x(pr.mergedAt ?? now), y: trunk))
          }
        }
      }
      // Over everything else, so it's never under a branch.
      ForEach(repos) { repo in
        if let trunk = layout.trunks[repo.repository],
          let pr = repo.merged.first(where: { $0.id == hoveredMerge })
        {
          MergeCard(pr: pr, opened: pr.createdAt)
            .position(
              x: min(max(x(pr.mergedAt ?? now), left + 120), width - 130), y: trunk + 36
            )
            .allowsHitTesting(false)
            .transition(.opacity)
        }
      }
    }
    .frame(height: layout.height, alignment: .top)
    .frame(maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
  }

  /// The window's start: the activity window, or for All, the oldest branch shown.
  private func windowStart(_ repos: [PRTree.Repo], now: Date) -> Date {
    switch store.activityWindow {
    case .day: return now.addingTimeInterval(-86_400)
    case .week: return now.addingTimeInterval(-7 * 86_400)
    case .all:
      let starts = repos.flatMap {
        $0.lanes.map(\.start) + $0.merged.map { $0.createdAt ?? $0.updatedAt }
      }
      let oldest = starts.min() ?? now
      return min(now.addingTimeInterval(-86_400), oldest.addingTimeInterval(-3600))
    }
  }

  private func width(_ lane: PRTree.Lane) -> CGFloat { hovered == lane.pr.id ? 3.5 : 2.5 }
  private func opacity(_ lane: PRTree.Lane) -> Double {
    hovered == nil || hovered == lane.pr.id ? 1 : 0.55
  }

  private func forkX(_ lane: PRTree.Lane, x: (Date) -> CGFloat) -> CGFloat { x(lane.start) }

  /// A branch: from its fork, down into its row, and along to now. A branch older than the
  /// window comes in from the left edge.
  private func branch(
    _ lane: PRTree.Lane, in repo: PRTree.Repo, layout: Layout, x: (Date) -> CGFloat,
    right: CGFloat
  ) -> Path? {
    guard let y = layout.lanes[lane.pr.id], let trunk = layout.trunks[repo.repository] else {
      return nil
    }
    let from = lane.parentID.flatMap { layout.lanes[$0] } ?? trunk
    let x0 = x(lane.start)
    let x1 = right
    var path = Path()
    if x0 <= TreeMetrics.leading + 0.5 {
      path.move(to: CGPoint(x: x0, y: y))
    } else {
      path.move(to: CGPoint(x: x0, y: from))
      path.addCurve(
        to: CGPoint(x: x0 + 24, y: y), control1: CGPoint(x: x0 + 16, y: from),
        control2: CGPoint(x: x0 + 6, y: y))
    }
    path.addLine(to: CGPoint(x: max(x1, x0 + 24), y: y))
    return path
  }

  /// The fork's ring on the line it leaves, and a merged branch's dot on main.
  private func dots(
    _ lane: PRTree.Lane, in repo: PRTree.Repo, layout: Layout, x: (Date) -> CGFloat,
    right: CGFloat, context: inout GraphicsContext
  ) {
    guard let y = layout.lanes[lane.pr.id], let trunk = layout.trunks[repo.repository] else {
      return
    }
    let color = (lane.pr.group?.color ?? Palette.draft).opacity(opacity(lane))
    let from = lane.parentID.flatMap { layout.lanes[$0] } ?? trunk
    let x0 = x(lane.start)
    if x0 > TreeMetrics.leading + 0.5 {
      let ring = Path(ellipseIn: CGRect(x: x0 - 4, y: from - 4, width: 8, height: 8))
      context.fill(ring, with: .color(.black))
      context.stroke(ring, with: .color(color), lineWidth: 2)
    }
    context.fill(
      Path(ellipseIn: CGRect(x: right - 5, y: y - 5, width: 10, height: 10)), with: .color(color))
  }

  /// Merged PRs on main: a faint arc from when each opened to where it merged, taller the
  /// longer it was open, and a dot where it merged. The one under the pointer stands out.
  private func merges(
    _ merged: [PullRequest], trunk: CGFloat, x: (Date) -> CGFloat,
    context: inout GraphicsContext
  ) {
    for pr in merged {
      guard let at = pr.mergedAt else { continue }
      let x1 = x(at)
      let x0 = min(x(pr.createdAt ?? at), x1 - 4)
      let lift = min(22, max(7, 6 + (x1 - x0) * 0.2))
      var arc = Path()
      arc.move(to: CGPoint(x: x0, y: trunk))
      arc.addCurve(
        to: CGPoint(x: x1, y: trunk), control1: CGPoint(x: x0, y: trunk - lift * 1.3),
        control2: CGPoint(x: x1, y: trunk - lift * 1.3))
      let lit = hoveredMerge == pr.id
      context.stroke(
        arc, with: .color(Palette.merged.opacity(lit ? 0.95 : 0.45)), lineWidth: lit ? 2 : 1.4)
    }
    for pr in merged {
      guard let at = pr.mergedAt else { continue }
      let point = CGPoint(x: x(at), y: trunk)
      context.fill(
        Path(ellipseIn: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)),
        with: .color(Palette.merged))
      if hoveredMerge == pr.id {
        context.stroke(
          Path(ellipseIn: CGRect(x: point.x - 7.5, y: point.y - 7.5, width: 15, height: 15)),
          with: .color(.white), lineWidth: 1.5)
      }
    }
  }

  /// A merged PR's dot as a control: hovering it shows which PR it is, a click opens it, and
  /// right-clicking offers what the list's rows do.
  private func mergeControl(_ pr: PullRequest, at point: CGPoint) -> some View {
    Button {
      if NSEvent.modifierFlags.contains(.command) {
        NSWorkspace.shared.open(pr.url)
      } else {
        open(pr)
      }
    } label: {
      Circle().fill(Color.clear).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .frame(width: 16, height: 16)
    .onHover { inside in
      withAnimation(Motion.hover) {
        if inside {
          hoveredMerge = pr.id
        } else if hoveredMerge == pr.id {
          hoveredMerge = nil
        }
      }
    }
    .contextMenu { PRContextMenu(pr: pr) }
    .accessibilityLabel("\(pr.title), number \(pr.number), merged")
    .position(point)
  }

  /// The PR's number and title over its branch, and its checks and state after now. The whole
  /// row opens the PR, and right-clicking it offers what the list's rows do.
  private func laneControls(_ lane: PRTree.Lane, y: CGFloat, from x0: CGFloat, right: CGFloat)
    -> some View
  {
    let pr = lane.pr
    let forked = x0 > TreeMetrics.leading + 0.5
    // After the fork, unless that leaves the title too little room before now.
    let labelX = max(
      TreeMetrics.leading + 8,
      min(max(TreeMetrics.leading, x0) + (forked ? 30 : 8), right - 260))
    let rowTop = y - TreeMetrics.laneHeight + 12
    let rowWidth = max(40, width - labelX + 8)
    let titleWidth = max(60, right - labelX - 8)
    let stateWidth = TreeMetrics.trailing - 16
    // Placed, not offset: an offset moves what's drawn but not where the pointer is felt.
    return ZStack {
      Button {
        if NSEvent.modifierFlags.contains(.command) {
          NSWorkspace.shared.open(pr.url)
        } else {
          open(pr)
        }
      } label: {
        Color.clear.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .frame(width: rowWidth, height: TreeMetrics.laneHeight)
      .onHover { inside in
        withAnimation(Motion.hover) {
          if inside {
            hovered = pr.id
          } else if hovered == pr.id {
            hovered = nil
          }
        }
      }
      .hint("Open PR")
      .contextMenu { PRContextMenu(pr: pr) }
      .accessibilityLabel(
        "\(pr.title), \(pr.repository) number \(pr.number), \(pr.stateLabel.text)"
      )
      .position(x: labelX - 8 + rowWidth / 2, y: rowTop + TreeMetrics.laneHeight / 2)
      (Text(verbatim: "#\(pr.number) ").foregroundStyle(.white.opacity(0.45))
        + Text(pr.title).foregroundStyle(
          .white.opacity(hovered == nil || hovered == pr.id ? 1 : 0.6))
        // A stacked branch whose fork is before the window says what it's built on.
        + Text(!forked ? lane.parentNumber.map { " · on #\($0)" } ?? "" : "")
        .foregroundStyle(.white.opacity(0.45)))
        .font(.system(size: 12, weight: .medium)).lineLimit(1)
        // On black, so a title over a fork's curve stays readable.
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black))
        .frame(width: titleWidth + 8, alignment: .leading)
        .position(x: labelX - 4 + (titleWidth + 8) / 2, y: y - 15)
        .allowsHitTesting(false)
      HStack(spacing: 6) {
        if pr.state == "OPEN" { CheckBadge(pr: pr) }
        // Failed checks already say so in red; the state would only repeat it.
        if pr.state != "OPEN" || pr.status != .failed {
          Text(pr.stateLabel.text).foregroundStyle(pr.stateLabel.color).lineLimit(1)
        }
      }
      .font(.system(size: 11.5, weight: .medium))
      .frame(width: stateWidth, alignment: .leading)
      .position(x: right + 14 + stateWidth / 2, y: y)
      .allowsHitTesting(false)
    }
  }

  /// Day or hour marks over the tree, and a dashed line at now.
  private func axis(start: Date, now: Date, x: @escaping (Date) -> CGFloat, height: CGFloat)
    -> some View
  {
    // A mark too close to now would sit on its label.
    let ticks = Self.ticks(from: start, to: now, window: store.activityWindow)
      .filter { x(now) - x($0.date) > 48 }
    return ZStack(alignment: .topLeading) {
      ForEach(ticks, id: \.date) { tick in
        Rectangle().fill(.white.opacity(0.05)).frame(width: 1, height: height)
          .offset(x: x(tick.date))
        Text(tick.label).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.3))
          .fixedSize().offset(x: x(tick.date) + 5, y: 4)
      }
      Path { path in
        path.move(to: CGPoint(x: x(now), y: 0))
        path.addLine(to: CGPoint(x: x(now), y: height))
      }
      .stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
      Text("now").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.3)).fixedSize()
        .offset(x: x(now) - 26, y: 4)
    }
    .allowsHitTesting(false)
  }

  private struct Tick {
    let date: Date
    let label: String
  }

  /// Every six hours over a day, each midnight over a week, and about six dates over All.
  private static func ticks(from start: Date, to now: Date, window: ActivityWindow) -> [Tick] {
    let calendar = Calendar.current
    switch window {
    case .day:
      var date = calendar.dateInterval(of: .hour, for: start)?.end ?? start
      while calendar.component(.hour, from: date) % 6 != 0 { date.addTimeInterval(3600) }
      var ticks: [Tick] = []
      while date < now.addingTimeInterval(-3600) {
        ticks.append(Tick(date: date, label: date.formatted(date: .omitted, time: .shortened)))
        date.addTimeInterval(6 * 3600)
      }
      return ticks
    case .week:
      var date = calendar.startOfDay(for: start.addingTimeInterval(86_400))
      var ticks: [Tick] = []
      while date < now.addingTimeInterval(-3 * 3600) {
        ticks.append(Tick(date: date, label: date.formatted(.dateTime.weekday(.abbreviated))))
        date = calendar.date(byAdding: .day, value: 1, to: date) ?? now
      }
      return ticks
    case .all:
      let span = now.timeIntervalSince(start)
      return (0..<6).map { index in
        let date = start.addingTimeInterval(span * Double(index) / 6)
        return Tick(date: date, label: date.formatted(.dateTime.day().month(.abbreviated)))
      }
    }
  }
}

/// A repository's name before its main line, with its owner's picture.
private struct RepoLabel: View {
  let repo: PRTree.Repo

  var body: some View {
    let parts = repo.repository.split(separator: "/")
    HStack(spacing: 7) {
      RepoAvatar(
        url: (repo.lanes.map(\.pr) + repo.merged).lazy.compactMap(\.ownerAvatar).first, size: 16)
      (Text(verbatim: parts.count > 1 ? "\(parts[0])/" : "").foregroundStyle(.white.opacity(0.45))
        + Text(verbatim: String(parts.last ?? "")).foregroundStyle(.white))
        .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.head)
    }
  }
}

/// Which merged PR a dot is: its number and title, when it merged, and how long it was open.
private struct MergeCard: View {
  let pr: PullRequest
  let opened: Date?

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      (Text(verbatim: "#\(pr.number) ").foregroundStyle(.white.opacity(0.45))
        + Text(pr.title).foregroundStyle(.white))
        .font(.system(size: 12, weight: .medium)).lineLimit(1)
      Text(detail).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.merged)
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .frame(maxWidth: 250, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.popover))
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline)
    )
    .shadow(color: .black.opacity(0.5), radius: 10, y: 5)
  }

  private var detail: String {
    guard let merged = pr.mergedAt else { return "Merged" }
    let when = "Merged \(merged.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    guard let opened, merged > opened else { return when }
    return "\(when) · open \(Format.age(opened, now: merged))"
  }
}

/// The tree's sizes. The repository's name sits left of its main line; each branch's state sits
/// right of now.
private enum TreeMetrics {
  static let axisHeight: CGFloat = 26
  static let repoHeight: CGFloat = 44
  static let laneHeight: CGFloat = 42
  static let repoGap: CGFloat = 12
  static let leading: CGFloat = 150
  static let trailing: CGFloat = 150
}
