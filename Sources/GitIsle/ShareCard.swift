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

  /// The day it merged, "Dec 1", or "opened Nov 28" for one not merged.
  private var timing: String? {
    let day = Date.FormatStyle().month(.abbreviated).day().locale(Locale(identifier: "en_US"))
    if let merged = pr.mergedAt { return merged.formatted(day) }
    guard let created = details.createdAt ?? pr.createdAt else { return nil }
    return "opened \(created.formatted(day))"
  }

  /// The card as a PNG, at twice its size.
  @MainActor func png() -> Data? {
    let renderer = ImageRenderer(content: self)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}

/// Sharing in a PR's right-click menu: its own card, or one of several merged PRs.
struct ShareCardActions: View {
  let store: IslandStore
  let pr: PullRequest

  var body: some View {
    Button("Share this PR…") { store.startSharing(pr, several: false) }
    if pr.mergedAt != nil {
      Button("Share with other merged PRs…") { store.startSharing(pr, several: true) }
    }
  }
}
