import IslandCore
import SwiftUI

/// A repository's rows in the list with its branch graph beside them, as GitLens draws one:
/// main is a grey line and its merged PRs are dots on it; each open PR is a dot on a line of its
/// own colour, which runs down to where the PR was opened and branches off main there, or off
/// the PR it's stacked on. The rows are the list's own; the graph follows where they are.
struct ListGraphSection: View {
  let prs: [PullRequest]
  let links: [String: PRStacks.Link]
  /// Each row's middle, as laid out, so the graph lines up with rows of any height.
  @State private var middles: [String: CGFloat] = [:]

  private static let space = "list-graph"

  var body: some View {
    let graph = PRTree.graph(prs, links: links)
    let inset = GraphMetrics.inset(lanes: graph.lanes)
    VStack(spacing: 0) {
      ForEach(graph.rows, id: \.pr.id) { row in
        PRRow(pr: row.pr, graphInset: inset)
          .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .named(Self.space)).midY
          } action: {
            middles[row.pr.id] = $0
          }
          .transition(.opacity)
      }
    }
    .overlay(alignment: .topLeading) {
      GraphColumn(graph: graph, middles: graph.rows.compactMap { middles[$0.pr.id] })
        .allowsHitTesting(false)
    }
    .coordinateSpace(name: Self.space)
  }
}

/// The graph's lines and dots, over the rows' left edge.
private struct GraphColumn: View {
  let graph: PRTree.Graph
  let middles: [CGFloat]

  var body: some View {
    Canvas { context, size in
      let rows = graph.rows
      guard middles.count == rows.count, let last = middles.last else { return }
      /// A row's middle, or a point between two rows, or below the last.
      func y(_ position: Double) -> CGFloat {
        let row = Int(position)
        let fraction = CGFloat(position - Double(row))
        guard row < rows.count - 1 else {
          return position >= Double(rows.count)
            ? size.height : last + (size.height - last) * fraction
        }
        return middles[row] + (middles[row + 1] - middles[row]) * fraction
      }
      // Main, through every row, and on to the bottom when a branch left it below the last.
      let deepest = rows.compactMap(\.fork?.position).max() ?? 0
      let mainX = GraphMetrics.x(0)
      var main = Path()
      main.move(to: CGPoint(x: mainX, y: 0))
      main.addLine(to: CGPoint(x: mainX, y: deepest > Double(rows.count - 1) ? size.height : last))
      context.stroke(main, with: .color(.white.opacity(0.28)), lineWidth: 2)
      // Each open PR's line, from its dot down to where it branched off.
      for (index, row) in rows.enumerated() {
        guard let fork = row.fork else { continue }
        let x = GraphMetrics.x(row.lane)
        let top = middles[index]
        let bottom = y(fork.position)
        var line = Path()
        line.move(to: CGPoint(x: x, y: top))
        if fork.position >= Double(rows.count) {
          // Opened before the oldest row: the line runs on off the bottom.
          line.addLine(to: CGPoint(x: x, y: size.height))
        } else {
          let bend = min(10, max(0, bottom - top - 4))
          line.addLine(to: CGPoint(x: x, y: bottom - bend))
          line.addCurve(
            to: CGPoint(x: GraphMetrics.x(fork.lane), y: bottom),
            control1: CGPoint(x: x, y: bottom),
            control2: CGPoint(x: x, y: bottom))
        }
        context.stroke(
          line, with: .color(GraphMetrics.color(row.lane)),
          style: StrokeStyle(
            lineWidth: 2, lineCap: .round, dash: row.pr.group == .draft ? [4, 3] : []))
      }
      // Dots last, over the lines: merged ones filled on main, open ones as rings.
      for (index, row) in rows.enumerated() {
        let center = CGPoint(x: GraphMetrics.x(row.lane), y: middles[index])
        if row.fork == nil {
          context.fill(
            Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)),
            with: .color(row.pr.group == .merged ? Palette.merged : .white.opacity(0.4)))
        } else {
          let ring = Path(
            ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
          context.fill(ring, with: .color(.black))
          context.stroke(ring, with: .color(GraphMetrics.color(row.lane)), lineWidth: 2.2)
        }
      }
    }
  }
}

/// A column per line, main first, and each branch line in a colour of its own, as GitLens gives
/// them.
private enum GraphMetrics {
  static let spacing: CGFloat = 14
  /// The rows' own side padding, which the graph starts after.
  static let rowPadding: CGFloat = 8

  static func x(_ lane: Int) -> CGFloat { rowPadding + 8 + CGFloat(lane) * spacing }
  static func inset(lanes: Int) -> CGFloat { 8 + CGFloat(max(lanes, 1)) * spacing + 4 }

  private static let colors: [Color] = [
    Color(red: 0.35, green: 0.65, blue: 1.0), Palette.open, Palette.attention,
    Color(red: 0.86, green: 0.38, blue: 0.64), Color(red: 0.22, green: 0.77, blue: 0.81),
  ]
  static func color(_ lane: Int) -> Color { colors[(max(lane, 1) - 1) % colors.count] }
}
