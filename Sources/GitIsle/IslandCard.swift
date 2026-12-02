import AppKit
import IslandCore
import SwiftUI

/// The share card's layout: GitIsle's island, with the work in the notch. A repository line
/// and a state tag, a big title, who did it, and three numbers. One PR's card and a card of
/// several draw it alike.
struct IslandCard: View {
  struct Stat {
    let value: String
    let label: String
    var color: Color = .white
    /// A mark before the value, such as the merged icon before a count of merged PRs.
    var glyph: Glyph?
  }

  var repoImage: NSImage?
  /// "useomnia/omnia", or "3 repositories".
  let repository: String
  /// "#5851" for one PR; nil for several.
  var number: String?
  let tag: (glyph: Glyph, label: String, color: Color)
  let title: String
  let author: String
  var authorImage: NSImage?
  /// When: "merged Dec 1", or "Nov 3 – Dec 1".
  var byline: String?
  let stats: [Stat]

  static let size = CGSize(width: 1200, height: 630)
  static let notch = CGRect(x: 44, y: 0, width: 1112, height: 488)

  var body: some View {
    ZStack(alignment: .topLeading) {
      IslandShore(notch: Self.notch)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 16) {
          picture(repoImage, size: 48, circular: false, fallback: repository)
          let parts = repository.split(separator: "/").map(String.init)
          (Text(verbatim: parts.count == 2 ? "\(parts[0])/" : "")
            .foregroundStyle(.white.opacity(0.5))
            + Text(verbatim: parts.last ?? repository))
            .font(.system(size: 28, weight: .semibold)).lineLimit(1)
          if let number {
            Text(verbatim: number).font(.system(size: 28, weight: .medium))
              .foregroundStyle(.white.opacity(0.4))
          }
          Spacer()
          HStack(spacing: 8) {
            GlyphView(glyph: tag.glyph, size: 20)
            Text(tag.label)
          }
          .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
          .padding(.horizontal, 18).padding(.vertical, 9)
          .background(Capsule().fill(tag.color))
        }
        Spacer(minLength: 18)
        Text(title).font(.system(size: 54, weight: .bold)).tracking(-1.3)
          .lineLimit(2).minimumScaleFactor(0.6)
        HStack(spacing: 14) {
          picture(authorImage, size: 38, circular: true, fallback: author)
          Text(author).font(.system(size: 25, weight: .medium))
          if let byline {
            Text(byline).font(.system(size: 23)).foregroundStyle(.white.opacity(0.5))
          }
        }
        .padding(.top, 18)
        Spacer(minLength: 18)
        HStack(alignment: .lastTextBaseline, spacing: 52) {
          ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 10) {
                if let glyph = stat.glyph { GlyphView(glyph: glyph, size: 30) }
                Text(stat.value).font(.system(size: 38, weight: .semibold)).monospacedDigit()
              }
              .foregroundStyle(stat.color)
              Text(stat.label).font(.system(size: 18)).foregroundStyle(.white.opacity(0.5))
            }
          }
          Spacer(minLength: 0)
          // The work is GitHub's: its mark in the notch. GitIsle signs the card in the sea.
          GlyphView(glyph: .github, size: 60).foregroundStyle(.white.opacity(0.9))
        }
      }
      .padding(.horizontal, 52).padding(.top, 44).padding(.bottom, 40)
      .frame(width: Self.notch.width, height: Self.notch.height, alignment: .topLeading)
      .offset(x: Self.notch.minX)
      HStack(spacing: 12) {
        Image(nsImage: ShareCard.logo).resizable().interpolation(.high)
          .aspectRatio(contentMode: .fit).frame(width: 56, height: 56)
        Text("GitIsle").font(.system(size: 34, weight: .semibold))
      }
      .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
      .padding(.leading, 36).padding(.bottom, 16)
      .frame(width: Self.size.width, height: Self.size.height, alignment: .bottomLeading)
    }
    .foregroundStyle(.white)
    .frame(width: Self.size.width, height: Self.size.height)
    .clipped()
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder private func picture(
    _ image: NSImage?, size: CGFloat, circular: Bool, fallback: String
  ) -> some View {
    let shape = RoundedRectangle(
      cornerRadius: circular ? size / 2 : size * 0.24, style: .continuous)
    if let image {
      Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        .clipShape(shape)
    } else {
      Text(String(fallback.first ?? "?").uppercased())
        .font(.system(size: size * 0.48, weight: .semibold))
        .frame(width: size, height: size)
        .background(shape.fill(.white.opacity(0.14)))
    }
  }

  /// The card as a PNG, at twice its size.
  @MainActor func png() -> Data? {
    let renderer = ImageRenderer(content: self)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}
