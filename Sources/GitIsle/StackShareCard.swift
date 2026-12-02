import AppKit
import IslandCore
import SwiftUI

/// An image of several PRs to post, such as a stack or a week's work, drawn as GitIsle's icon:
/// the PRs sit in the notch, ringed by sand, foam and sea. 1200 × 630, rendered at twice that.
struct StackShareCard: View {
  /// How the notch lays out its PRs.
  enum Layout: String, CaseIterable {
    /// One PR a row, across the notch.
    case list
    /// Two columns of compact rows, for up to ten PRs.
    case grid
    /// One PR a row down a line of merge marks, with when each merged.
    case timeline
  }

  let pullRequests: [PullRequest]
  var layout: Layout = .list
  /// Your own words beside the repository, such as "Shipped this week".
  var headline: String?
  /// Each repository owner's picture, by repository, read before rendering.
  var ownerImages: [String: NSImage] = [:]

  static let size = CGSize(width: 1200, height: 630)
  /// The most PRs listed; past that, the last row says how many more.
  static let maxRows = 6
  /// The notch: inset from the sides, hanging from the top edge.
  static let notch = CGRect(x: 44, y: 0, width: 1112, height: 472)
  /// The notch's height below its header, for the rows.
  static let listHeight: CGFloat = 340

  var body: some View {
    ZStack(alignment: .topLeading) {
      IslandShore(notch: Self.notch)
      VStack(alignment: .leading, spacing: 0) {
        header
        Group {
          switch layout {
          case .list: rows
          case .grid: grid
          case .timeline: timeline
          }
        }
        .padding(.top, 14)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 48).padding(.top, 34).padding(.bottom, 26)
      .frame(width: Self.notch.width, height: Self.notch.height, alignment: .topLeading)
      .offset(x: Self.notch.minX)
      footer
        .frame(width: Self.size.width - 96, alignment: .leading)
        .offset(x: 48, y: Self.size.height - 70)
    }
    .foregroundStyle(.white)
    .frame(width: Self.size.width, height: Self.size.height)
    .clipped()
    .environment(\.colorScheme, .dark)
  }

  private var repositories: [String] {
    var seen: [String] = []
    for pr in pullRequests where !seen.contains(pr.repository) { seen.append(pr.repository) }
    return seen
  }

  /// A repository for each owner, the first one met, for its picture.
  private var owners: [String] {
    var seen: Set<String> = []
    return repositories.filter { repository in
      seen.insert(repository.split(separator: "/").first.map(String.init) ?? repository).inserted
    }
  }

  private var header: some View {
    HStack(spacing: 14) {
      // One picture per owner, overlapping when the PRs come from several.
      HStack(spacing: -10) {
        ForEach(owners.prefix(3), id: \.self) { repository in
          owner(repository).overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.black, lineWidth: 3))
        }
      }
      if let headline, !headline.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          Text(headline).font(.system(size: 34, weight: .bold)).lineLimit(1)
          Text("\(title) · \(pullRequests.count) merged").font(.system(size: 20, weight: .medium))
            .foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
      } else {
        Text(title).font(.system(size: 30, weight: .semibold)).lineLimit(1)
        Text("· \(pullRequests.count) merged").font(.system(size: 26, weight: .medium))
          .foregroundStyle(.white.opacity(0.45)).lineLimit(1).fixedSize()
      }
      Spacer(minLength: 16)
      Image(nsImage: ShareCard.logo).resizable().interpolation(.high)
        .aspectRatio(contentMode: .fit).frame(width: 54, height: 54)
    }
  }

  /// "orbit/web" for one repository, "orbit" for one owner's several, else "3 repositories".
  private var title: String {
    let repos = repositories
    if repos.count == 1 { return repos[0] }
    let owners = Set(repos.map { $0.split(separator: "/").first.map(String.init) ?? $0 })
    return owners.count == 1 ? owners.first ?? "" : "\(repos.count) repositories"
  }

  @ViewBuilder private func owner(_ repository: String) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    if let image = ownerImages[repository] {
      Image(nsImage: image).resizable().interpolation(.high).frame(width: 44, height: 44)
        .clipShape(shape)
    } else {
      Text(String(repository.first ?? "?").uppercased())
        .font(.system(size: 21, weight: .semibold)).frame(width: 44, height: 44)
        .background(shape.fill(Color(white: 0.18)))
    }
  }

  private var rows: some View {
    let overflow = pullRequests.count > Self.maxRows
    let shown = pullRequests.prefix(overflow ? Self.maxRows - 1 : Self.maxRows)
    // The rows share the notch's height, so a card of two isn't mostly empty and one of six
    // still fits; fewer rows also get larger titles.
    let rowCount = CGFloat(shown.count + (overflow ? 1 : 0))
    let height = min(104, Self.listHeight / max(1, rowCount))
    let titleSize: CGFloat = height >= 90 ? 34 : height >= 70 ? 30 : 26
    return VStack(spacing: 0) {
      ForEach(Array(shown.enumerated()), id: \.element.id) { index, pr in
        HStack(spacing: 18) {
          GlyphView(glyph: .merge, size: 26).foregroundStyle(Palette.merged)
            .frame(width: 30)
          Text(pr.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(1)
          Spacer(minLength: 20)
          Text(verbatim: reference(pr)).font(.system(size: 22, weight: .medium))
            .foregroundStyle(.white.opacity(0.42)).fixedSize()
          changes(pr).frame(width: 170, alignment: .trailing)
        }
        .frame(height: height)
        .overlay(alignment: .bottom) {
          if index < shown.count - 1 || overflow {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
          }
        }
      }
      if overflow {
        Text("and \(pullRequests.count - shown.count) more")
          .font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.5))
          .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
          .padding(.leading, 48)
      }
    }
  }

  /// The most PRs a card lists; past that, the last tile says how many more.
  static let maxTiles = 24

  /// How tiles lay out for a number of PRs: fewer PRs get bigger tiles that also carry the
  /// title, more get smaller ones with the number and lines only.
  struct TileStyle {
    let columns: Int
    /// Title lines a tile shows; none in the compact styles.
    let titleLines: Int
    let numberSize: CGFloat
    let titleSize: CGFloat
    let linesSize: CGFloat

    static func forCount(_ count: Int) -> TileStyle {
      switch count {
      case ...1: TileStyle(columns: 1, titleLines: 2, numberSize: 54, titleSize: 44, linesSize: 34)
      case 2: TileStyle(columns: 2, titleLines: 3, numberSize: 44, titleSize: 30, linesSize: 28)
      case 3...4: TileStyle(columns: 2, titleLines: 1, numberSize: 34, titleSize: 24, linesSize: 24)
      case 5...9: TileStyle(columns: 3, titleLines: 0, numberSize: 32, titleSize: 0, linesSize: 23)
      case 10...15:
        TileStyle(columns: 3, titleLines: 0, numberSize: 26, titleSize: 0, linesSize: 21)
      default: TileStyle(columns: 4, titleLines: 0, numberSize: 22, titleSize: 0, linesSize: 17)
      }
    }
  }

  /// The PRs as tiles, sized by how many there are, up to `maxTiles`.
  private var grid: some View {
    let overflow = pullRequests.count > Self.maxTiles
    let shown = Array(pullRequests.prefix(overflow ? Self.maxTiles - 1 : Self.maxTiles))
    let cells = shown.count + (overflow ? 1 : 0)
    let style = TileStyle.forCount(cells)
    let rows = max(1, Int((Double(cells) / Double(style.columns)).rounded(.up)))
    let gap: CGFloat = style.columns >= 4 ? 10 : 14
    let height = (Self.listHeight - gap * CGFloat(rows - 1)) / CGFloat(rows)
    return LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: gap + 8), count: style.columns),
      alignment: .leading, spacing: gap
    ) {
      ForEach(shown, id: \.id) { pr in
        tile(pr, style: style).frame(height: height)
      }
      if overflow {
        Text("+\(pullRequests.count - shown.count) more")
          .font(.system(size: style.numberSize * 0.8, weight: .semibold))
          .foregroundStyle(.white.opacity(0.55))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .frame(height: height)
      }
    }
  }

  @ViewBuilder private func tile(_ pr: PullRequest, style: TileStyle) -> some View {
    let shape = RoundedRectangle(cornerRadius: style.columns >= 4 ? 12 : 18, style: .continuous)
    Group {
      if style.titleLines > 0 {
        // Number and lines on top, the title under them.
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 12) {
            GlyphView(glyph: .merge, size: style.numberSize * 0.72)
              .foregroundStyle(Palette.merged)
            Text(verbatim: "#\(pr.number)").font(.system(size: style.numberSize, weight: .bold))
              .monospacedDigit().fixedSize()
            Spacer(minLength: 8)
            lines(pr, size: style.linesSize)
          }
          Text(pr.title).font(.system(size: style.titleSize, weight: .semibold))
            .foregroundStyle(.white.opacity(0.88)).lineLimit(style.titleLines)
            .multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }
        .padding(style.columns == 1 ? 34 : 24)
      } else {
        HStack(spacing: style.numberSize * 0.4) {
          GlyphView(glyph: .merge, size: style.numberSize * 0.8).foregroundStyle(Palette.merged)
          Text(verbatim: "#\(pr.number)").font(.system(size: style.numberSize, weight: .semibold))
            .monospacedDigit().fixedSize()
          Spacer(minLength: 4)
          lines(pr, size: style.linesSize)
        }
        .padding(.horizontal, style.columns >= 4 ? 12 : 16)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(shape.fill(.white.opacity(0.05)))
  }

  /// Each PR down a line of merge marks, oldest at the top, with when it merged.
  private var timeline: some View {
    let overflow = pullRequests.count > Self.maxRows
    let shown = Array(
      pullRequests.sorted { ($0.mergedAt ?? .distantPast) < ($1.mergedAt ?? .distantPast) }
        .suffix(overflow ? Self.maxRows - 1 : Self.maxRows))
    let rowCount = CGFloat(shown.count + (overflow ? 1 : 0))
    let height = min(100, Self.listHeight / max(1, rowCount))
    let titleSize: CGFloat = height >= 90 ? 32 : height >= 70 ? 28 : 25
    return VStack(alignment: .leading, spacing: 0) {
      if overflow {
        Text("\(pullRequests.count - shown.count) earlier")
          .font(.system(size: 21, weight: .medium)).foregroundStyle(.white.opacity(0.45))
          .frame(height: height).padding(.leading, 52)
      }
      ForEach(Array(shown.enumerated()), id: \.element.id) { index, pr in
        HStack(spacing: 22) {
          ZStack {
            Rectangle().fill(Palette.merged.opacity(0.35)).frame(width: 3)
              .padding(.top, index == 0 && !overflow ? height / 2 : 0)
              .padding(.bottom, index == shown.count - 1 ? height / 2 : 0)
            Circle().fill(Palette.merged).frame(width: 18, height: 18)
              .overlay(Circle().stroke(Color(white: 0.04), lineWidth: 4))
          }
          .frame(width: 30, height: height)
          Text(pr.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(1)
          Spacer(minLength: 20)
          Text(verbatim: reference(pr)).font(.system(size: 21, weight: .medium))
            .foregroundStyle(.white.opacity(0.42)).fixedSize()
          if let merged = pr.mergedAt {
            Text(merged, format: .dateTime.month(.abbreviated).day())
              .font(.system(size: 21, weight: .medium)).foregroundStyle(Palette.merged)
              .frame(width: 96, alignment: .trailing)
          }
        }
        .frame(height: height)
      }
    }
  }

  /// "+342 −61" for a row, compact.
  @ViewBuilder private func lines(_ pr: PullRequest, size: CGFloat) -> some View {
    if let added = pr.additions, let removed = pr.deletions {
      HStack(spacing: size * 0.3) {
        Text("+\(ShareCard.count(added))").foregroundStyle(Palette.open)
        if removed > 0 {
          Text("−\(ShareCard.count(removed))").foregroundStyle(Palette.failed)
        }
      }
      .font(.system(size: size, weight: .medium)).monospacedDigit()
      // Large counts shrink to fit their tile rather than spill into the next.
      .lineLimit(1).minimumScaleFactor(0.55)
    }
  }

  /// "#428", with the repository's name when the card spans several.
  private func reference(_ pr: PullRequest) -> String {
    guard repositories.count > 1 else { return "#\(pr.number)" }
    let name = pr.repository.split(separator: "/").last.map(String.init) ?? pr.repository
    return "\(name) #\(pr.number)"
  }

  @ViewBuilder private func changes(_ pr: PullRequest) -> some View {
    if let added = pr.additions, let removed = pr.deletions {
      HStack(spacing: 10) {
        Text("+\(ShareCard.count(added))").foregroundStyle(Palette.open)
        Text("−\(ShareCard.count(removed))").foregroundStyle(Palette.failed)
      }
      .font(.system(size: 22, weight: .medium)).monospacedDigit()
    }
  }

  /// Over the sea: when the work ran, first merge to last, on the left; the lines added and
  /// removed across every PR, in their colours, on the right.
  private var footer: some View {
    let added = pullRequests.compactMap(\.additions).reduce(0, +)
    let removed = pullRequests.compactMap(\.deletions).reduce(0, +)
    let shadow = Color(red: 0.03, green: 0.16, blue: 0.32).opacity(0.75)
    return HStack(alignment: .lastTextBaseline, spacing: 14) {
      if let span {
        Text(span).font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
      }
      Spacer()
      Text("+\(ShareCard.count(added))").foregroundStyle(Color(red: 0.55, green: 0.95, blue: 0.6))
      Text("−\(ShareCard.count(removed))").foregroundStyle(Color(red: 1, green: 0.62, blue: 0.6))
      Text("lines").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
    }
    .font(.system(size: 30, weight: .heavy)).monospacedDigit()
    .shadow(color: shadow, radius: 5, y: 2)
  }

  /// "Nov 20 – Dec 1 · 12 days", from the first merge to the last; one date for a single day.
  private var span: String? {
    let dates = pullRequests.compactMap(\.mergedAt).sorted()
    guard let first = dates.first, let last = dates.last else { return nil }
    let day = Date.FormatStyle().month(.abbreviated).day().locale(Locale(identifier: "en_US"))
    let calendar = Calendar.current
    let days =
      (calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)
      ).day ?? 0)
      + 1
    if days <= 1 { return first.formatted(day) }
    return "\(first.formatted(day)) – \(last.formatted(day)) · \(days) days"
  }

  /// The card as a PNG, at twice its size.
  @MainActor func png() -> Data? {
    let renderer = ImageRenderer(content: self)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}

/// The icon's shore around a notch: bands of sea from deep to shallow, a white line of foam,
/// then sand, each edge rippled a little differently, as in GitIsle's icon.
struct IslandShore: View {
  let notch: CGRect

  /// From the outside in: how far each band reaches past the notch, and its colour.
  private static let bands: [(reach: CGFloat, color: Color)] = [
    (190, Color(red: 0.16, green: 0.45, blue: 0.70)),
    (150, Color(red: 0.20, green: 0.55, blue: 0.76)),
    (114, Color(red: 0.25, green: 0.65, blue: 0.80)),
    (84, Color(red: 0.38, green: 0.76, blue: 0.82)),
    (60, Color(red: 0.56, green: 0.86, blue: 0.84)),
    (44, Color.white),
    (39, Color(red: 0.96, green: 0.90, blue: 0.74)),
    (22, Color(red: 0.92, green: 0.83, blue: 0.62)),
  ]

  var body: some View {
    ZStack {
      Color(red: 0.12, green: 0.36, blue: 0.62)
      ForEach(Array(Self.bands.enumerated()), id: \.offset) { index, band in
        ShoreBand(notch: notch, reach: band.reach, seed: Double(index) * 1.7)
          .fill(band.color)
      }
      UnevenRoundedRectangle(
        bottomLeadingRadius: 58, bottomTrailingRadius: 58, style: .continuous
      )
      .fill(Color(white: 0.04))
      .frame(width: notch.width, height: notch.height)
      .position(x: notch.midX, y: notch.midY)
    }
  }
}

/// The notch grown by `reach`, its sides and bottom rippled like a shoreline. The ripple runs
/// along the edge as one wave, so corners join the sides without a step.
private struct ShoreBand: Shape {
  let notch: CGRect
  let reach: CGFloat
  let seed: Double

  func path(in rect: CGRect) -> Path {
    let outer = notch.insetBy(dx: -reach, dy: 0)
    let radius: CGFloat = 58 + reach
    let bottom = notch.maxY + reach
    let side = bottom - radius + 12
    let arc = CGFloat.pi / 2 * radius
    let straight = outer.width - 2 * radius
    let length = side + arc + straight + arc + side
    // A point on the plain edge at distance `d` from the top-left, and the outward normal.
    func edge(_ d: CGFloat) -> (CGPoint, CGVector) {
      var d = d
      if d < side { return (CGPoint(x: outer.minX, y: d - 12), CGVector(dx: -1, dy: 0)) }
      d -= side
      if d < arc {
        let angle = CGFloat.pi - d / radius
        return (
          CGPoint(
            x: outer.minX + radius + cos(angle) * radius, y: bottom - radius + sin(angle) * radius),
          CGVector(dx: cos(angle), dy: sin(angle))
        )
      }
      d -= arc
      if d < straight {
        return (CGPoint(x: outer.minX + radius + d, y: bottom), CGVector(dx: 0, dy: 1))
      }
      d -= straight
      if d < arc {
        let angle = CGFloat.pi / 2 - d / radius
        return (
          CGPoint(
            x: outer.maxX - radius + cos(angle) * radius, y: bottom - radius + sin(angle) * radius),
          CGVector(dx: cos(angle), dy: sin(angle))
        )
      }
      d -= arc
      return (CGPoint(x: outer.maxX, y: bottom - radius - d), CGVector(dx: 1, dy: 0))
    }
    // Gentle on the sides, where the sand is thin; fuller along the bottom.
    func ripple(_ d: CGFloat) -> CGFloat {
      let amplitude = 2 + reach * 0.045
      return amplitude * (sin(d / 47 + seed) + 0.45 * sin(d / 19 + seed * 2.3))
    }
    var path = Path()
    var d: CGFloat = 0
    var first = true
    while d <= length {
      let (point, normal) = edge(d)
      let wobble = ripple(d)
      let moved = CGPoint(x: point.x + normal.dx * wobble, y: point.y + normal.dy * wobble)
      if first {
        path.move(to: moved)
        first = false
      } else {
        path.addLine(to: moved)
      }
      d += 5
    }
    path.closeSubpath()
    return path
  }
}
