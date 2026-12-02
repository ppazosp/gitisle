import AppKit
import IslandCore
import SwiftUI

/// An image of several merged PRs to post, such as a stack or a project, on GitIsle's island:
/// your title for them, who did the work and over how long, and what it adds up to.
struct StackShareCard: View {
  let pullRequests: [PullRequest]
  /// Your own words for the work, such as "MCP Overhaul".
  var headline: String?
  /// The repository owner's picture, read before rendering.
  var repoImage: NSImage?
  var author: String?
  var authorImage: NSImage?

  var body: some View {
    let added = pullRequests.compactMap(\.additions).reduce(0, +)
    let removed = pullRequests.compactMap(\.deletions).reduce(0, +)
    IslandCard(
      repoImage: repoImage, repository: repository,
      tag: (.merge, "Merged", Palette.merged),
      title: headline.flatMap { $0.isEmpty ? nil : $0 } ?? "\(pullRequests.count) pull requests",
      author: author ?? pullRequests.first?.author ?? "", authorImage: authorImage,
      byline: span,
      stats: [
        .init(
          value: ShareCard.count(pullRequests.count),
          label: pullRequests.count == 1 ? "PR merged" : "PRs merged", color: Palette.merged,
          glyph: .merge),
        .init(value: "+\(ShareCard.count(added))", label: "lines added", color: Palette.open),
        .init(value: "−\(ShareCard.count(removed))", label: "lines removed", color: Palette.failed),
      ])
  }

  /// "useomnia/omnia" for one repository, "useomnia" for one owner's several, else how many.
  private var repository: String {
    var repos: [String] = []
    for pr in pullRequests where !repos.contains(pr.repository) { repos.append(pr.repository) }
    if repos.count == 1 { return repos[0] }
    let owners = Set(repos.map { $0.split(separator: "/").first.map(String.init) ?? $0 })
    return owners.count == 1 ? owners.first ?? "" : "\(repos.count) repositories"
  }

  /// "Nov 3 – Dec 1", the first merge to the last; one date when they all merged that day.
  private var span: String? {
    let dates = pullRequests.compactMap(\.mergedAt).sorted()
    guard let first = dates.first, let last = dates.last else { return nil }
    let day = Date.FormatStyle().month(.abbreviated).day().locale(Locale(identifier: "en_US"))
    if Calendar.current.isDate(first, inSameDayAs: last) { return first.formatted(day) }
    return "\(first.formatted(day)) – \(last.formatted(day))"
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
    // An uneven coast, like the logo's: long swells every band shares, so sand, foam and
    // shallows bulge together, plus a lumpier edge of each band's own. Wavelengths that don't
    // divide each other keep the pattern from repeating along the card.
    func ripple(_ d: CGFloat) -> CGFloat {
      let swell = sin(d / 211 + 0.6) + 0.7 * sin(d / 89 + 2.1) + 0.45 * sin(d / 53 + 4.0)
      let own = sin(d / 37 + seed) + 0.6 * sin(d / 17 + seed * 2.3) + 0.3 * sin(d / 9 + seed * 3.1)
      return (8 + reach * 0.06) * swell + (2.5 + reach * 0.03) * own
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
