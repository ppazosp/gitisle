import AppKit
import IslandCore
import SwiftUI

/// One new feature: a picture of it in the island, and what it does in a line or two.
struct WhatsNewPage: Equatable {
  let title: String
  let text: String
  /// The picture's name in the app's resources, without its extension.
  let image: String
  /// On the first page, the version it introduces, drawn in place of a picture.
  var cover: String?
  /// A screenshot sits in a frame; a picture on its own, such as the icon, doesn't.
  var framed = true
}

/// "What's new" after an update: each release's new features since the one last seen, a
/// page each, with Skip, Back and Next as setup has.
struct WhatsNewTour: Equatable {
  let version: String
  let pages: [WhatsNewPage]
  var index = 0

  var page: WhatsNewPage { pages[index] }
  var isLast: Bool { index == pages.count - 1 }

  /// Notes by release. A release without new features to show has none.
  static let releases: [String: [WhatsNewPage]] = [
    "0.5.3": [
      WhatsNewPage(
        title: "Close or revert a PR",
        text:
          "Close a draft or open PR from its menu. On a merged PR, Revert opens a draft PR that "
          + "undoes it.",
        image: "whats-new-close")
    ],
    "0.5.1": [
      WhatsNewPage(
        title: "Change a PR from the list",
        text:
          "Click a PR's icon, or right-click it, to mark it ready, queue it or turn it back into "
          + "a draft. Merging still asks you to press and hold.",
        image: "whats-new-list-menu"),
      WhatsNewPage(
        title: "Drag cards across the board",
        text:
          "Drop a card on another column to make that change on GitHub. It moves at once, and "
          + "goes back if GitHub says no.",
        image: "whats-new-board-drag"),
      WhatsNewPage(
        title: "Your PRs as a tree",
        text:
          "A third view beside List and Board: each repository's main branch as a line, with a "
          + "branch for every open PR and a dot for each merge.",
        image: "whats-new-tree"),
    ],
    "0.5.0": [
      WhatsNewPage(
        title: "A new icon",
        text: "Your notch as an island, with a ring around it for your checks.",
        image: "whats-new-look", framed: false),
      WhatsNewPage(
        title: "Merge from the island",
        text:
          "Click a PR's state on its page to mark it ready, queue it or merge it. Merging asks "
          + "you to press and hold, so it never happens by accident.",
        image: "whats-new-merge"),
      WhatsNewPage(
        title: "See why a check failed",
        text:
          "A failed check opens to the end of its log, where the error is. Re-run the failed "
          + "ones from the same page.",
        image: "whats-new-checks"),
      WhatsNewPage(
        title: "The conversation, in the island",
        text: "Read a PR's comments under its checks, with their reactions, and reply without "
          + "opening GitHub.",
        image: "whats-new-comments"),
      WhatsNewPage(
        title: "Share your work",
        text:
          "Share a PR as a card to post anywhere, or a group of merged PRs under your own "
          + "title. Use Share on a PR's page.",
        image: "whats-new-share"),
      WhatsNewPage(
        title: "And lots of polish",
        text: "Small adjustments, fixes and shortcuts all over the island.",
        image: "whats-new-polish"),
    ],
  ]

  /// The running version, from the app's Info.plist.
  static var currentVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  /// The tour of releases newer than the one last seen, up to this one; nil when there's
  /// nothing new.
  init?(lastSeen: String?, current: String = currentVersion) {
    let versions = WhatsNew.unseen(Array(Self.releases.keys), lastSeen: lastSeen, current: current)
    let pages = versions.flatMap { Self.releases[$0] ?? [] }
    guard let newest = versions.last, !pages.isEmpty else { return nil }
    version = newest
    self.pages = [Self.cover(newest, features: pages.count)] + pages
  }

  private init(version: String, pages: [WhatsNewPage]) {
    self.version = version
    self.pages = pages
  }

  /// The newest release's notes whatever was seen, for captures.
  static func all() -> WhatsNewTour? {
    guard
      let newest = releases.keys.max(by: { AppRelease.isNewer($1, than: $0) }),
      let pages = releases[newest]
    else { return nil }
    return WhatsNewTour(version: newest, pages: [cover(newest, features: pages.count)] + pages)
  }

  /// The first page: the version, big, under confetti, and how many features follow.
  static func cover(_ version: String, features: Int) -> WhatsNewPage {
    WhatsNewPage(
      title: "GitIsle \(version) is here",
      text:
        "\(features) new \(features == 1 ? "thing" : "things") to show you. Skip whenever you like.",
      image: "", cover: version)
  }
}

/// The current page: its picture, its title and its line.
struct WhatsNewView: View {
  @Bindable var store: IslandStore
  @Binding var contentHeight: CGFloat

  var body: some View {
    MeasuredColumn {
      if let tour = store.whatsNew {
        VStack(alignment: .leading, spacing: 12) {
          if let version = tour.page.cover {
            WhatsNewCover(version: version)
          } else {
            WhatsNewPicture(name: tour.page.image, framed: tour.page.framed)
          }
          Text(tour.page.title).font(.system(size: 20, weight: .semibold))
          // Room for two lines on every page, for the same reason.
          Text(tour.page.text).font(.system(size: 13.5))
            .foregroundStyle(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 38, alignment: .top)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28).padding(.top, 16).padding(.bottom, 16)
        .id(tour.index)
        .transition(.opacity)
      }
    } onHeight: {
      contentHeight = $0
    }
    .animation(Motion.snappy, value: store.whatsNew?.index)
  }
}

/// The first page's picture: confetti over the version, as tall as the pictures, unframed.
private struct WhatsNewCover: View {
  let version: String

  var body: some View {
    VStack(spacing: 10) {
      Text("🎉").font(.system(size: 84))
      Text(version).font(.system(size: 44, weight: .bold)).monospacedDigit()
    }
    .frame(maxWidth: .infinity)
    .frame(height: 280)
    .accessibilityHidden(true)
  }
}

/// A feature's picture from the app's resources, as wide as the page allows, centred.
private struct WhatsNewPicture: View {
  let name: String
  var framed = true

  var body: some View {
    if let image = Bundle.main.image(forResource: name) {
      Image(nsImage: image).resizable().interpolation(.high)
        .aspectRatio(image.size, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: framed ? 12 : 0, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.white.opacity(framed ? 0.08 : 0), lineWidth: 1)
        )
        // One height on every page, so the island doesn't resize from page to page.
        .frame(maxWidth: .infinity, maxHeight: 280)
        .frame(height: 280)
        .accessibilityHidden(true)
    }
  }
}

/// The header: "What's new in 0.5.0" and a dot for each page.
struct WhatsNewHeader: View {
  let tour: WhatsNewTour

  var body: some View {
    HStack(spacing: 10) {
      Text("What's new in GitIsle \(tour.version)").font(.system(size: 14, weight: .semibold))
      Spacer()
      HStack(spacing: 6) {
        ForEach(tour.pages.indices, id: \.self) { index in
          Capsule()
            .fill(
              .white.opacity(index == tour.index ? 0.9 : index < tour.index ? 0.45 : 0.15)
            )
            .frame(width: index == tour.index ? 16 : 6, height: 6)
        }
      }
      .animation(Motion.snappy, value: tour.index)
      .accessibilityElement()
      .accessibilityLabel("Page \(tour.index + 1) of \(tour.pages.count)")
    }
  }
}

/// Skip on the left, Back and Next on the right, as setup has.
struct WhatsNewFooter: View {
  @Bindable var store: IslandStore

  var body: some View {
    if let tour = store.whatsNew {
      HStack(spacing: 8) {
        Button("Skip") { store.finishWhatsNew() }
          .buttonStyle(.plain).font(.system(size: 12.5))
          .foregroundStyle(.white.opacity(0.45))
          .opacity(tour.isLast ? 0 : 1).disabled(tour.isLast)
        Spacer()
        if tour.index > 0 {
          Button("Back") { move(-1) }
            .buttonStyle(IslandButtonStyle(prominent: false))
        }
        Button(tour.isLast ? "Done" : "Next") {
          if tour.isLast { store.finishWhatsNew() } else { move(1) }
        }
        .buttonStyle(IslandButtonStyle(prominent: true))
        .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 24).padding(.bottom, 6.5)
    }
  }

  private func move(_ offset: Int) {
    guard let tour = store.whatsNew else { return }
    let next = tour.index + offset
    guard tour.pages.indices.contains(next) else { return }
    withAnimation(Motion.snappy) { store.whatsNew?.index = next }
  }
}
