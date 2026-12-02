import IslandCore
import SwiftUI

/// What kind of change a PR was, from its conventional-commit title: "feat(mcp): …" is a
/// feature. The share card's charts colour PRs by it.
enum ChangeKind: String, CaseIterable {
  case feat, fix, refactor, test, docs, perf, chore

  init(title: String) {
    let prefix = title.prefix { $0.isLetter }.lowercased()
    switch prefix {
    case "feat": self = .feat
    case "fix": self = .fix
    case "refactor": self = .refactor
    case "test": self = .test
    case "docs": self = .docs
    case "perf": self = .perf
    default: self = .chore
    }
  }

  var color: Color {
    switch self {
    case .feat: Palette.merged
    case .fix: Color(red: 0.94, green: 0.53, blue: 0.24)
    case .refactor: Color(red: 0.35, green: 0.65, blue: 1)
    case .test: Palette.open
    case .docs: Color(red: 0.82, green: 0.66, blue: 1)
    case .perf: Palette.merging
    case .chore: Color(white: 0.55)
    }
  }

  var label: String {
    switch self {
    case .feat: "feature"
    case .fix: "fix"
    case .refactor: "refactor"
    case .test: "test"
    case .docs: "docs"
    case .perf: "perf"
    case .chore: "chore"
    }
  }
}

extension PullRequest {
  var kind: ChangeKind { ChangeKind(title: title) }
  /// Lines changed, at least one, for sizing.
  var size: Double { Double(max(1, (additions ?? 0) + (deletions ?? 0))) }
}

/// The kinds a card's PRs include, with how many of each, most first.
struct KindLegend: View {
  let pullRequests: [PullRequest]

  var body: some View {
    let counts = Dictionary(grouping: pullRequests, by: \.kind).mapValues(\.count)
    HStack(spacing: 20) {
      ForEach(ChangeKind.allCases.filter { counts[$0] != nil }, id: \.self) { kind in
        HStack(spacing: 7) {
          Circle().fill(kind.color).frame(width: 12, height: 12)
          Text("\(counts[kind] ?? 0) \(kind.label)")
        }
      }
    }
    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
  }
}

/// A treemap: each PR a tile whose area follows its lines changed, coloured by kind, with its
/// number where it fits.
struct MosaicChart: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let items = pullRequests.sorted { $0.size > $1.size }
      let weights = items.map { pow($0.size, 0.6) }
      let rects = Squarify.layout(weights, in: CGRect(origin: .zero, size: size))
      for (pr, rect) in zip(items, rects) {
        let tile = rect.insetBy(dx: 2.5, dy: 2.5)
        guard tile.width > 2, tile.height > 2 else { continue }
        context.fill(
          Path(roundedRect: tile, cornerRadius: min(10, tile.width / 4, tile.height / 4)),
          with: .color(pr.kind.color.opacity(0.85)))
        let font = min(30, tile.height * 0.42, tile.width / 4.2)
        if font >= 11 {
          context.draw(
            Text(verbatim: "#\(pr.number)").font(.system(size: font, weight: .bold))
              .foregroundStyle(.black.opacity(0.78)),
            at: CGPoint(x: tile.midX, y: tile.midY))
        }
      }
    }
  }
}

/// Islands: each PR a circle sized by its lines, packed around the middle, numbered when
/// there's room.
struct ArchipelagoChart: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let items = pullRequests.sorted { $0.size > $1.size }
      let area = size.width * size.height * 0.5
      let total = items.reduce(0) { $0 + pow($1.size, 0.7) }
      var placed: [(CGPoint, CGFloat)] = []
      for pr in items {
        let radius = max(5, sqrt(area * pow(pr.size, 0.7) / total / .pi))
        let center = Self.place(radius, among: placed, in: size)
        placed.append((center, radius))
        let circle = Path(
          ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(circle, with: .color(pr.kind.color.opacity(0.88)))
        let font = min(28, radius * 0.5)
        if font >= 10 {
          context.draw(
            Text(verbatim: "#\(pr.number)").font(.system(size: font, weight: .bold))
              .foregroundStyle(.black.opacity(0.75)),
            at: center)
        }
      }
    }
  }

  /// The free spot nearest the middle, along a spiral, for a circle of `radius`.
  static func place(_ radius: CGFloat, among placed: [(CGPoint, CGFloat)], in size: CGSize)
    -> CGPoint
  {
    let middle = CGPoint(x: size.width / 2, y: size.height / 2)
    var angle: CGFloat = 0
    var distance: CGFloat = 0
    while distance < max(size.width, size.height) {
      // Wider than tall: stretch the spiral sideways.
      let point = CGPoint(
        x: middle.x + cos(angle) * distance * 1.9, y: middle.y + sin(angle) * distance * 0.9)
      let inside =
        point.x - radius >= 0 && point.x + radius <= size.width && point.y - radius >= 0
        && point.y + radius <= size.height
      if inside
        && placed.allSatisfy({ hypot($0.0.x - point.x, $0.0.y - point.y) >= $0.1 + radius + 4 })
      {
        return point
      }
      angle += 0.35
      distance += 0.6
    }
    return middle
  }
}

/// A merge graph in GitHub's network style: main runs left to right, one column per day that
/// had merges, and each PR is a branch curving into main on its day. Days fan their branches
/// out above and below; the biggest PR of each day carries its number.
struct MergeGraph: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let calendar = Calendar.current
      let items = pullRequests.filter { $0.mergedAt != nil }
      let days = Dictionary(grouping: items) { calendar.startOfDay(for: $0.mergedAt!) }
      let order = days.keys.sorted()
      guard !order.isEmpty else { return }
      let axis: CGFloat = 26
      let mainY = (size.height - axis) / 2
      let left: CGFloat = 24
      let right = size.width - 24
      let step = order.count > 1 ? (right - left) / CGFloat(order.count - 1) : 0
      let busiest = days.values.map(\.count).max() ?? 1
      let perSide = CGFloat((busiest + 1) / 2)
      let laneGap = min(30, (mainY - 16) / max(1, perSide))
      let reach = min(70, max(18, step * 0.85))
      let background = Color(white: 0.04)

      var main = Path()
      main.move(to: CGPoint(x: 0, y: mainY))
      main.addLine(to: CGPoint(x: size.width, y: mainY))
      context.stroke(main, with: .color(.white.opacity(0.28)), lineWidth: 3)

      for (column, day) in order.enumerated() {
        let x = order.count > 1 ? left + CGFloat(column) * step : size.width / 2
        let prs = (days[day] ?? []).sorted { $0.size > $1.size }
        for (index, pr) in prs.enumerated() {
          // 0 above, 1 below, 2 above further out, …
          let level = CGFloat(index / 2 + 1)
          let y = index % 2 == 0 ? mainY - level * laneGap : mainY + level * laneGap
          var branch = Path()
          branch.move(to: CGPoint(x: x - reach, y: y))
          branch.addLine(to: CGPoint(x: x - reach * 0.45, y: y))
          branch.addCurve(
            to: CGPoint(x: x, y: mainY), control1: CGPoint(x: x - reach * 0.1, y: y),
            control2: CGPoint(x: x, y: y))
          context.stroke(
            branch, with: .color(pr.kind.color),
            style: StrokeStyle(lineWidth: 3, lineCap: .round))
          let dot: CGFloat = 9
          context.fill(
            Path(
              ellipseIn: CGRect(x: x - reach - dot / 2, y: y - dot / 2, width: dot, height: dot)),
            with: .color(pr.kind.color))
          if index == 0 && step >= 44 {
            context.draw(
              Text(verbatim: "#\(pr.number)").font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.85)),
              at: CGPoint(x: x - reach, y: y - 14), anchor: .leading)
          }
        }
        // The day's merge on main, ringed in the background so it reads as a commit.
        let node: CGFloat = 13
        let ring = CGRect(x: x - node / 2, y: mainY - node / 2, width: node, height: node)
        context.fill(Path(ellipseIn: ring.insetBy(dx: -3, dy: -3)), with: .color(background))
        context.fill(Path(ellipseIn: ring), with: .color(.white.opacity(0.9)))
        // Dates under the axis, as many as fit.
        let every = max(1, Int((60 / max(1, step)).rounded(.up)))
        if column % every == 0 || column == order.count - 1 {
          context.draw(
            Text(day, format: .dateTime.month(.abbreviated).day())
              .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45)),
            at: CGPoint(x: x, y: size.height - axis / 2))
        }
      }
    }
  }
}

/// One timeline with a pin per PR: a dot on the line at its merge, sized by its lines and
/// coloured by kind, the biggest lifted on stems with their numbers, alternating above and
/// below so they don't collide.
struct PinTimeline: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let items = pullRequests.filter { $0.mergedAt != nil }
        .sorted { $0.mergedAt! < $1.mergedAt! }
      guard let first = items.first?.mergedAt, let last = items.last?.mergedAt else { return }
      let span = max(1, last.timeIntervalSince(first))
      let lineY = size.height / 2
      let left: CGFloat = 30
      let right = size.width - 30
      func x(_ date: Date) -> CGFloat {
        left + (right - left) * CGFloat(date.timeIntervalSince(first) / span)
      }
      var line = Path()
      line.move(to: CGPoint(x: 0, y: lineY))
      line.addLine(to: CGPoint(x: size.width, y: lineY))
      context.stroke(line, with: .color(.white.opacity(0.25)), lineWidth: 2)
      let biggest = items.map(\.size).max() ?? 1

      // Labels for the biggest PRs, placed in four heights, each skipping a spot it would
      // overlap.
      let heights: [CGFloat] = [-58, 58, -112, 112, -166, 166].filter { abs($0) < lineY - 10 }
      var taken: [CGRect] = []
      var labelled: [(PullRequest, CGFloat, CGFloat)] = []
      for pr in items.sorted(by: { $0.size > $1.size }) {
        let px = x(pr.mergedAt!)
        for offset in heights {
          let box = CGRect(x: px - 30, y: lineY + offset - 11, width: 60, height: 22)
          if box.minX >= 0, box.maxX <= size.width,
            !taken.contains(where: { $0.intersects(box.insetBy(dx: -4, dy: -2)) })
          {
            taken.append(box)
            labelled.append((pr, px, offset))
            break
          }
        }
      }
      for (pr, px, offset) in labelled {
        var stem = Path()
        stem.move(to: CGPoint(x: px, y: lineY))
        stem.addLine(to: CGPoint(x: px, y: lineY + offset + (offset < 0 ? 11 : -11)))
        context.stroke(stem, with: .color(pr.kind.color.opacity(0.55)), lineWidth: 1.5)
        let label = CGRect(x: px - 30, y: lineY + offset - 11, width: 60, height: 22)
        context.fill(Path(roundedRect: label, cornerRadius: 11), with: .color(pr.kind.color))
        context.draw(
          Text(verbatim: "#\(pr.number)").font(.system(size: 13, weight: .bold))
            .foregroundStyle(.black.opacity(0.8)),
          at: CGPoint(x: label.midX, y: label.midY))
      }
      for pr in items {
        let radius = 3 + 9 * CGFloat(sqrt(pr.size / biggest))
        let px = x(pr.mergedAt!)
        context.fill(
          Path(
            ellipseIn: CGRect(
              x: px - radius, y: lineY - radius, width: radius * 2, height: radius * 2)),
          with: .color(pr.kind.color.opacity(0.9)))
      }
      context.draw(
        Text(first, format: .dateTime.month(.abbreviated).day())
          .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45)),
        at: CGPoint(x: left, y: size.height - 6), anchor: .leading)
      context.draw(
        Text(last, format: .dateTime.month(.abbreviated).day())
          .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45)),
        at: CGPoint(x: right, y: size.height - 6), anchor: .trailing)
    }
  }
}

/// A skyline: one bar per PR along time, as tall as its lines changed, the biggest numbered.
struct SkylineChart: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let items = pullRequests.filter { $0.mergedAt != nil }
        .sorted { $0.mergedAt! < $1.mergedAt! }
      guard !items.isEmpty else { return }
      let gap: CGFloat = items.count > 60 ? 2 : 4
      let width = max(3, (size.width - gap * CGFloat(items.count - 1)) / CGFloat(items.count))
      let top = items.map { log10($0.size + 1) }.max() ?? 1
      let labelled = Set(
        items.sorted { $0.size > $1.size }.prefix(max(3, items.count / 6)).map(\.id))
      for (index, pr) in items.enumerated() {
        let height = max(6, (size.height - 34) * CGFloat(log10(pr.size + 1) / top))
        let bar = CGRect(
          x: CGFloat(index) * (width + gap), y: size.height - height, width: width, height: height)
        context.fill(
          Path(roundedRect: bar, cornerRadius: min(5, width / 2)), with: .color(pr.kind.color))
        if labelled.contains(pr.id) {
          context.draw(
            Text(verbatim: "#\(pr.number)").font(
              .system(size: min(15, max(11, width)), weight: .bold)
            )
            .foregroundStyle(.white.opacity(0.85)),
            at: CGPoint(x: bar.midX, y: bar.minY - 12))
        }
      }
    }
  }
}

/// Squarified treemap layout: rectangles for weights, as close to square as it can.
enum Squarify {
  static func layout(_ weights: [Double], in rect: CGRect) -> [CGRect] {
    let total = weights.reduce(0, +)
    guard total > 0 else { return weights.map { _ in .zero } }
    let scale = Double(rect.width * rect.height) / total
    var areas = weights.map { $0 * scale }
    var result: [CGRect] = []
    var free = rect
    while !areas.isEmpty {
      let side = Double(min(free.width, free.height))
      var row: [Double] = []
      var best = Double.infinity
      while let next = areas.first {
        let candidate = row + [next]
        let worst = Self.worst(candidate, side: side)
        if worst > best { break }
        best = worst
        row = candidate
        areas.removeFirst()
      }
      let sum = row.reduce(0, +)
      if free.width >= free.height {
        let w = CGFloat(sum / Double(free.height))
        var y = free.minY
        for area in row {
          let h = CGFloat(area) / w
          result.append(CGRect(x: free.minX, y: y, width: w, height: h))
          y += h
        }
        free = CGRect(x: free.minX + w, y: free.minY, width: free.width - w, height: free.height)
      } else {
        let h = CGFloat(sum / Double(free.width))
        var x = free.minX
        for area in row {
          let w = CGFloat(area) / h
          result.append(CGRect(x: x, y: free.minY, width: w, height: h))
          x += w
        }
        free = CGRect(x: free.minX, y: free.minY + h, width: free.width, height: free.height - h)
      }
    }
    return result
  }

  private static func worst(_ row: [Double], side: Double) -> Double {
    let sum = row.reduce(0, +)
    guard let largest = row.max(), let smallest = row.min(), sum > 0 else { return .infinity }
    let side2 = side * side
    return max(side2 * largest / (sum * sum), (sum * sum) / (side2 * smallest))
  }
}
