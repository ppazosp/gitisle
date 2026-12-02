import AppKit
import IslandCore
import SwiftUI

/// An image of several PRs to post, such as a stack or a week's work, drawn as GitIsle's icon:
/// the PRs sit in the notch, ringed by sand, foam and sea. 1200 × 630, rendered at twice that.
struct StackShareCard: View {
  let pullRequests: [PullRequest]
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
        rows.padding(.top, 12)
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
      Text(title).font(.system(size: 30, weight: .semibold)).lineLimit(1)
      Text("· \(pullRequests.count) pull requests").font(.system(size: 26, weight: .medium))
        .foregroundStyle(.white.opacity(0.45)).lineLimit(1).fixedSize()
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
          GlyphView(glyph: pr.glyph, size: 26).foregroundStyle(pr.glyphColor)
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

  /// Totals over the sea: lines added and removed across every PR on the card.
  private var footer: some View {
    let added = pullRequests.compactMap(\.additions).reduce(0, +)
    let removed = pullRequests.compactMap(\.deletions).reduce(0, +)
    let merged = pullRequests.filter { $0.group == .merged }.count
    return HStack(spacing: 26) {
      HStack(spacing: 14) {
        Text("+\(ShareCard.count(added))")
        Text("−\(ShareCard.count(removed))")
      }
      .font(.system(size: 28, weight: .bold)).monospacedDigit()
      if merged > 0 {
        Text("\(merged) merged").font(.system(size: 24, weight: .semibold))
      }
      Spacer()
      Text("GitIsle").font(.system(size: 24, weight: .bold)).opacity(0.85)
    }
    .shadow(color: Color(red: 0.05, green: 0.22, blue: 0.4).opacity(0.6), radius: 6, y: 2)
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
