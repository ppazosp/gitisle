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

/// A merge graph: main runs left to right through time, and each PR is a branch curving in
/// to merge at its date, its number at the branch's start.
struct MergeGraph: View {
  let pullRequests: [PullRequest]

  var body: some View {
    Canvas { context, size in
      let items = pullRequests.filter { $0.mergedAt != nil }
        .sorted { $0.mergedAt! < $1.mergedAt! }
      guard let first = items.first?.mergedAt, let last = items.last?.mergedAt else { return }
      let span = max(1, last.timeIntervalSince(first))
      let mainY = size.height / 2
      let left: CGFloat = 70
      let right = size.width - 20
      func x(_ date: Date) -> CGFloat {
        left + (right - left) * CGFloat(date.timeIntervalSince(first) / span)
      }
      var main = Path()
      main.move(to: CGPoint(x: 0, y: mainY))
      main.addLine(to: CGPoint(x: size.width, y: mainY))
      context.stroke(main, with: .color(.white.opacity(0.35)), lineWidth: 4)
      // Lanes above and below main; each branch takes the nearest lane free at its start.
      let lanes = max(2, min(5, Int((size.height / 2 - 20) / 34)))
      var laneEnds = [CGFloat](repeating: -.infinity, count: lanes * 2)
      let length: CGFloat = 92
      for pr in items {
        let end = x(pr.mergedAt!)
        let start = end - length
        let order = (0..<(lanes * 2)).sorted { ($0 % lanes) < ($1 % lanes) }
        let lane = order.first { laneEnds[$0] < start - 8 } ?? order[0]
        laneEnds[lane] = end
        let step = CGFloat(lane % lanes + 1) * (size.height / 2 - 14) / CGFloat(lanes)
        let y = lane < lanes ? mainY - step : mainY + step
        var branch = Path()
        branch.move(to: CGPoint(x: start, y: y))
        branch.addLine(to: CGPoint(x: end - 40, y: y))
        branch.addCurve(
          to: CGPoint(x: end, y: mainY), control1: CGPoint(x: end - 14, y: y),
          control2: CGPoint(x: end, y: y + (mainY - y) * 0.4))
        let width = 2 + min(6, log10(pr.size) * 1.6)
        context.stroke(branch, with: .color(pr.kind.color), lineWidth: width)
        context.fill(
          Path(ellipseIn: CGRect(x: end - 7, y: mainY - 7, width: 14, height: 14)),
          with: .color(pr.kind.color))
        context.draw(
          Text(verbatim: "#\(pr.number)").font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white.opacity(0.85)),
          at: CGPoint(x: start, y: y - 12), anchor: .leading)
      }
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
