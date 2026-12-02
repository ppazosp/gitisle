import AppKit
import IslandCore
import SwiftUI

/// An image of a PR to post, on GitIsle's island: whose repository, who wrote it, its state,
/// and how much it changed. 1200 × 630, the shape link previews use, rendered at twice that.
struct ShareCard: View {
  let pr: PullRequest
  let details: PullRequestDetails
  /// The repository owner's and the author's pictures, read before rendering since an image
  /// renderer can't wait for them.
  var repoImage: NSImage?
  var authorImage: NSImage?

  static let size = CGSize(width: 1200, height: 630)
  /// The palm tree without the icon's backing, which the app bundle carries; builds run
  /// outside the bundle use the app icon.
  @MainActor static let logo =
    Bundle.main.image(forResource: "Logo") ?? NSApp.applicationIconImage ?? NSImage()

  /// "5,159": the card is posted for anyone to read, so it doesn't follow this Mac's locale.
  static func count(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: "en_US")))
  }

  var body: some View {
    IslandCard(
      repoImage: repoImage, repository: pr.repository, number: "#\(pr.number)", tag: stateTag,
      title: pr.title, author: details.author ?? pr.author ?? "", authorImage: authorImage,
      byline: timing,
      stats: [
        .init(
          value: "+\(Self.count(details.additions))", label: "lines added", color: Palette.open),
        .init(
          value: "−\(Self.count(details.deletions))", label: "lines removed",
          color: Palette.failed),
        .init(
          value: Self.count(details.changedFiles),
          label: details.changedFiles == 1 ? "file touched" : "files touched"),
      ])
  }

  /// The PR's state as GitHub colours it: merged, merging, open, draft, or closed.
  private var stateTag: (glyph: Glyph, label: String, color: Color) {
    switch pr.group {
    case .merged: (.merge, "Merged", Palette.merged)
    case .merging: (.mergeQueue, "Merging", Palette.merging)
    case .draft: (.draft, "Draft", Palette.draft)
    case .open: (.pullRequest, "Open", Palette.open)
    case nil: (.closed, "Closed", Palette.failed)
    }
  }

  /// "merged after 3h 12m", from opening to merging, or "opened 2h ago" for one still open.
  private var timing: String? {
    guard let created = details.createdAt ?? pr.createdAt else { return nil }
    if let merged = pr.mergedAt {
      let seconds = merged.timeIntervalSince(created)
      return "merged after "
        + (seconds < 86_400 * 2 ? Format.duration(seconds) : "\(Int(seconds / 86_400)) days")
    }
    let age = Format.age(created)
    return age == "now" ? "opened just now" : "opened \(age) ago"
  }

  /// The card as a PNG, at twice its size.
  @MainActor func png() -> Data? {
    let renderer = ImageRenderer(content: self)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}

/// "Copy card" and "Save card…" for a PR, in a menu or a context menu.
struct ShareCardActions: View {
  let store: IslandStore
  let pr: PullRequest

  var body: some View {
    Button("Copy share card") { Task { await store.copyShareCard(for: pr) } }
    Button("Save share card…") { Task { await store.saveShareCard(for: pr) } }
  }
}
