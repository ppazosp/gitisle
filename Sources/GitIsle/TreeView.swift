import IslandCore
import SwiftUI

/// Your PRs as a tree: a main line for each repository, and a branch for each PR that forks off
/// it when the PR was opened and, once merged, joins back in when it merged. A stacked PR forks
/// off the PR it sits on. Time runs left to right over the activity window, up to now.
struct TreeView: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  let heightLimit: CGFloat
  @State private var width: CGFloat = 0
  @State private var hovered: String?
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
        trunks[repo.repository] = y + TreeMetrics.repoHeight / 2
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
      let oldest = repos.flatMap(\.lanes).map(\.start).min() ?? now
      return min(now.addingTimeInterval(-86_400), oldest.addingTimeInterval(-3600))
    }
  }

  private func width(_ lane: PRTree.Lane) -> CGFloat { hovered == lane.pr.id ? 3.5 : 2.5 }
  private func opacity(_ lane: PRTree.Lane) -> Double {
    hovered == nil || hovered == lane.pr.id ? 1 : 0.55
  }

  private func forkX(_ lane: PRTree.Lane, x: (Date) -> CGFloat) -> CGFloat { x(lane.start) }

  /// A branch: from its fork, down into its row, along to now, or back into main where it
  /// merged. A branch older than the window comes in from the left edge.
  private func branch(
    _ lane: PRTree.Lane, in repo: PRTree.Repo, layout: Layout, x: (Date) -> CGFloat,
    right: CGFloat
  ) -> Path? {
    guard let y = layout.lanes[lane.pr.id], let trunk = layout.trunks[repo.repository] else {
      return nil
    }
    let from = lane.parentID.flatMap { layout.lanes[$0] } ?? trunk
    let x0 = x(lane.start)
    let x1 = lane.pr.mergedAt.map(x) ?? right
    var path = Path()
    if x0 <= TreeMetrics.leading + 0.5 {
      path.move(to: CGPoint(x: x0, y: y))
    } else {
      path.move(to: CGPoint(x: x0, y: from))
      path.addCurve(
        to: CGPoint(x: x0 + 24, y: y), control1: CGPoint(x: x0 + 16, y: from),
        control2: CGPoint(x: x0 + 6, y: y))
    }
    if lane.pr.mergedAt != nil {
      let end = max(x1, x0 + 48)
      path.addLine(to: CGPoint(x: end - 24, y: y))
      path.addCurve(
        to: CGPoint(x: end, y: trunk), control1: CGPoint(x: end - 6, y: y),
        control2: CGPoint(x: end - 16, y: trunk))
    } else {
      path.addLine(to: CGPoint(x: max(x1, x0 + 24), y: y))
    }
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
    if let merged = lane.pr.mergedAt {
      let end = max(x(merged), x0 + 48)
      context.fill(
        Path(ellipseIn: CGRect(x: end - 5.5, y: trunk - 5.5, width: 11, height: 11)),
        with: .color(color))
    } else {
      context.fill(
        Path(ellipseIn: CGRect(x: right - 5, y: y - 5, width: 10, height: 10)),
        with: .color(color))
    }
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
      // A merged branch says when, by its title: its line ends where it merged, not at now.
      (Text(verbatim: "#\(pr.number) ").foregroundStyle(.white.opacity(0.45))
        + Text(pr.title).foregroundStyle(
          .white.opacity(hovered == nil || hovered == pr.id ? 1 : 0.6))
        + Text(pr.mergedAt.map { " · Merged \(Format.age($0)) ago" } ?? "")
        .foregroundStyle(Palette.merged)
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
      .opacity(pr.mergedAt == nil ? 1 : 0)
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
      RepoAvatar(url: repo.lanes.lazy.compactMap(\.pr.ownerAvatar).first, size: 16)
      (Text(verbatim: parts.count > 1 ? "\(parts[0])/" : "").foregroundStyle(.white.opacity(0.45))
        + Text(verbatim: String(parts.last ?? "")).foregroundStyle(.white))
        .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.head)
    }
  }
}

/// The tree's sizes. The repository's name sits left of its main line; each branch's state sits
/// right of now.
private enum TreeMetrics {
  static let axisHeight: CGFloat = 26
  static let repoHeight: CGFloat = 34
  static let laneHeight: CGFloat = 42
  static let repoGap: CGFloat = 12
  static let leading: CGFloat = 150
  static let trailing: CGFloat = 150
}
