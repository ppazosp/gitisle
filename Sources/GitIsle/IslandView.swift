import AppKit
import IslandCore
import SwiftUI

struct IslandView: View {
  @Bindable var store: IslandStore
  let metrics: IslandMetrics
  @State private var contentHeight: CGFloat = 220
  /// The widest side of the live pill's content, measured by `CompactBar`.
  @State private var liveSide: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let presentation = store.presentation
    let size = size(for: presentation)
    let ear = metrics.ear(for: presentation)
    let shape = IslandShape(
      ear: ear, radius: metrics.cornerRadius(for: presentation), attached: metrics.hasNotch)
    ZStack(alignment: .top) {
      if presentation == .idle {
        // Nothing to show; the island is still a hover and click target.
        Color.clear.contentShape(Rectangle()).onTapGesture { store.expanded = true }
          .accessibilityElement()
          .accessibilityLabel("GitIsle")
          .accessibilityHint("Expands the island")
          .accessibilityAddTraits(.isButton)
      } else {
        if presentation == .expanded {
          ExpandedIsland(store: store, metrics: metrics, contentHeight: $contentHeight)
            .transition(.islandContent)
        }
        // The live bar stays where it is when the island opens, beside the notch, so it can still
        // be clicked; banners move to the open island's activity row.
        if presentation != .expanded || store.isLive {
          VStack(spacing: 0) {
            CompactBar(store: store, metrics: metrics, side: $liveSide)
            if presentation == .banner, let event = store.recentEvent {
              EventBanner(event: event)
                .id(event.id)
                .transition(.islandContent)
            }
          }
          .frame(width: presentation == .expanded ? metrics.liveWidth(side: liveSide) : nil)
          .transition(.islandContent)
        }
      }
    }
    .coordinateSpace(.named(ChecksPreview.space))
    .overlay {
      // Over everything in the island, so it can preview the live bar's rings too.
      GeometryReader { proxy in
        if presentation == .expanded, let preview = store.checksPreview {
          let placement = Dropdown.Placement(
            anchor: preview.anchor, trailing: preview.anchor.midX > proxy.size.width / 2)
          let size = proxy.size
          ZStack(alignment: .topLeading) {
            Color.clear
            if preview.pinned {
              let dismissArea = ChecksDismissArea(anchor: preview.anchor)
              dismissArea.fill(.black.opacity(0.001), style: FillStyle(eoFill: true))
                .contentShape(dismissArea, eoFill: true)
                .onTapGesture { store.closeChecksPreview() }
                .accessibilityHidden(true)
            }
            ChecksPopover(store: store, preview: preview)
              .alignmentGuide(.leading) { -placement.x(width: $0.width, in: size) }
              .alignmentGuide(.top) { -placement.y(height: $0.height, in: size) }
              .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
          }
        }
      }
    }
    .overlay { HintLayer(store: store) }
    .environment(store)
    .padding(.horizontal, ear)
    .frame(width: size.width, height: size.height, alignment: .top)
    .overlay {
      if presentation == .banner, store.settings.bannerTimer, let event = store.recentEvent {
        BannerTime(
          color: event.kind.color, shownAt: store.bannerShownAt, ear: ear,
          radius: metrics.cornerRadius(for: presentation), attached: metrics.hasNotch
        )
        .id(event.id)
        .transition(.opacity)
      }
    }
    .background(.black)
    .clipShape(shape)
    .background {
      shape.fill(.black)
        .shadow(
          color: .black.opacity([.idle, .live].contains(presentation) ? 0 : 0.45), radius: 18,
          y: 10)
    }
    .contentShape(shape)
    .contextMenu {
      Text(
        "GitIsle \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
      )
      Button("Settings…") { store.openSettings() }
      Divider()
      Button("Quit GitIsle") { NSApp.terminate(nil) }
    }
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      store.islandSize = $0
    }
    .animation(
      reduceMotion
        ? .easeInOut(duration: 0.15)
        : [.idle, .live].contains(presentation) ? Motion.collapse : Motion.morph,
      value: presentation
    )
    .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: size)
    // The activity row comes and goes with notifications.
    .animation(reduceMotion ? nil : Motion.morph, value: ExpandedIsland.showsActivity(store))
    .padding(.top, metrics.topGap)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  private func size(for presentation: IslandStore.Presentation) -> CGSize {
    switch presentation {
    case .idle:
      return metrics.idleSize
    case .live:
      return CGSize(
        width: metrics.liveWidth(side: liveSide) + 2 * metrics.ear, height: metrics.closedHeight)
    case .banner:
      let banner = metrics.bannerSize(liveWidth: metrics.liveWidth(side: liveSide))
      return CGSize(width: banner.width + 2 * metrics.ear, height: banner.height)
    case .expanded:
      let chrome = ExpandedIsland.chromeHeight(metrics, store: store)
      let board =
        store.activityLayout == .board && !store.showingSettings
        && !store.showingTour && store.detailsPullRequest == nil
      let details =
        store.detailsPullRequest != nil && !store.showingSettings
        && !store.showingTour
      let width =
        store.showingSettings && !store.showingTour
        ? metrics.settingsWidth
        : board
          ? metrics.boardWidth(columns: store.sections.count)
          : details ? metrics.detailsWidth : metrics.expandedWidth
      return CGSize(
        width: width + 2 * metrics.ear,
        height: min(
          // Settings and a PR's page grow with the screen, so more of them shows at once.
          details ? metrics.maxTallHeight : ExpandedIsland.maxHeight(metrics, store: store),
          chrome + max(contentHeight, ExpandedIsland.repositoryPickerHeight(store))))
    }
  }
}

// MARK: - Compact

private struct CompactBar: View {
  let store: IslandStore
  let metrics: IslandMetrics
  /// Reports the wider side's natural width, so the island can grow to fit it.
  @Binding var side: CGFloat
  @State private var leadingWidth: CGFloat = 0
  @State private var trailingWidth: CGFloat = 0

  /// The open island has room for arrows to move between live PRs.
  private var showsArrows: Bool { store.expanded && store.livePullRequests.count > 1 }

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: 6) {
        if showsArrows { chevron("chevron.left", -1) }
        leading
      }
      .fixedSize()
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: { width in
        leadingWidth = width
        side = max(leadingWidth, trailingWidth)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // Reserved for the camera housing: content is never laid out under the notch.
      Color.clear.frame(width: metrics.liveGap)
      HStack(spacing: 6) {
        trailing
        if showsArrows { chevron("chevron.right", 1) }
      }
      .fixedSize()
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: { width in
        trailingWidth = width
        side = max(leadingWidth, trailingWidth)
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .font(.system(size: 13, weight: .semibold))
    .monospacedDigit()
    .lineLimit(1)
    .padding(.horizontal, metrics.livePadding)
    .frame(maxWidth: .infinity, minHeight: metrics.closedHeight, maxHeight: metrics.closedHeight)
    .contentShape(Rectangle())
    // The top row is about one PR; clicking opens it. A hover opens the island under it.
    .onTapGesture {
      if let pr = store.livePullRequest {
        NSWorkspace.shared.open(pr.url)
      } else {
        store.expanded = true
      }
    }
    .onHover { store.liveHovered = $0 }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(accessibilityText)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint(
      store.livePullRequest == nil ? "Expands the island" : "Opens the pull request on GitHub")
  }

  // Icons and numbers only: the closed island is too small for sentences.
  @ViewBuilder private var leading: some View {
    if let pr = store.livePullRequest {
      HStack(spacing: 6) {
        if pr.isMerging {
          GlyphView(glyph: .mergeQueue, size: 15).foregroundStyle(Palette.merging)
            .phaseAnimator([1.0, 0.45]) { glyph, opacity in
              glyph.opacity(opacity)
            } animation: { _ in
              .easeInOut(duration: 1.1)
            }
        } else {
          // Which PR it is on the left, as GitHub marks it; its checks on the right.
          GlyphView(glyph: pr.glyph, size: 14).foregroundStyle(pr.group?.color ?? Palette.open)
        }
        Text(verbatim: "#\(pr.number)")
      }
      .id(pr.id)
      .transition(.liveTurn)
      if store.livePullRequests.count > 1 {
        Text(verbatim: "\(store.liveIndex + 1)/\(store.livePullRequests.count)")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.white.opacity(0.45))
          .contentTransition(.numericText(value: Double(store.liveIndex)))
      }
    }
  }

  @ViewBuilder private var trailing: some View {
    if let pr = store.livePullRequest {
      Group {
        if pr.isMerging {
          HStack(spacing: 6) {
            // The merge queue's checks, as the ring shows the PR's own while they run.
            if let queue = pr.queueChecks {
              CheckRing(summary: queue, size: 14, lineWidth: 2.2)
                .checksControl(pr, queue: true, liveBar: true)
            }
            if let since = pr.mergingSince {
              // How long the PR has been merging; the system updates the timer without polling.
              Text(since, style: .timer)
                .foregroundStyle(Palette.merging)
                .multilineTextAlignment(.trailing)
                .fixedSize()
            } else if let queue = pr.queueChecks {
              Text(verbatim: "\(queue.passed)/\(queue.total)").foregroundStyle(.white.opacity(0.6))
            }
          }
        } else if let summary = pr.checkSummary {
          HStack(spacing: 6) {
            CheckRing(summary: summary, size: 14, lineWidth: 2.2)
              .checksControl(pr, queue: false, liveBar: true)
            Text(verbatim: "\(summary.passed)/\(summary.total)")
              .foregroundStyle(.white.opacity(0.6))
              .contentTransition(.numericText(value: Double(summary.passed)))
          }
        } else {
          // Checks have started but GitHub hasn't counted them yet.
          GlyphView(glyph: .clock, size: 14).foregroundStyle(Palette.merging)
        }
      }
      .id(pr.id)
      .transition(.liveTurn)
    }
  }

  private func chevron(_ symbol: String, _ offset: Int) -> some View {
    Button {
      store.stepLive(offset)
    } label: {
      Image(systemName: symbol).font(.system(size: 10, weight: .bold))
        .foregroundStyle(.white.opacity(0.6))
        .frame(width: 22, height: metrics.closedHeight)
        // The arrow's click reaches out to the island's edge, so a click just beside it steps
        // through live PRs instead of falling through to the bar and opening one on GitHub.
        .padding(offset < 0 ? .leading : .trailing, metrics.livePadding)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(offset < 0 ? .leading : .trailing, -metrics.livePadding)
    .accessibilityLabel(offset < 0 ? "Previous live pull request" : "Next live pull request")
  }

  private var accessibilityText: String {
    var parts = ["GitIsle"]
    if let pr = store.livePullRequest {
      parts.append(
        pr.isMerging ? "pull request \(pr.number) merging" : "checks running on \(pr.number)")
    }
    if store.livePullRequests.count > 1 {
      parts.append("\(store.liveIndex + 1) of \(store.livePullRequests.count) live")
    }
    return parts.joined(separator: ", ")
  }

}

// MARK: - Banner

private struct EventBanner: View {
  let event: IslandEvent

  var body: some View {
    Button {
      NSWorkspace.shared.open(event.url)
    } label: {
      HStack(spacing: 11) {
        GlyphView(glyph: event.kind.eventGlyph, size: 16)
          .foregroundStyle(event.kind.color)
          .frame(width: 32, height: 32)
          .background(Circle().fill(event.kind.color.opacity(0.18)))
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(event.reference).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
          }
          Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
        .lineLimit(1)
        Spacer(minLength: 4)
      }
      .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(title): \(event.detail)")
    .accessibilityHint("Opens the pull request on GitHub")
  }

  /// "Checks failed: unit" when the failing checks are known; other notes, such as the projects
  /// behind a preview, lead the second line instead.
  private var title: String {
    guard event.kind == .failed, let note = event.note else { return event.kind.eventTitle }
    return "\(event.kind.eventTitle): \(note)"
  }

  private var detail: String {
    guard event.kind != .failed, let note = event.note else { return event.detail }
    return "\(note) · \(event.detail)"
  }
}

extension IslandEvent {
  /// "owner/repo #12" from the stored "owner/repo #12 · Merged" title: the PR it is about.
  var reference: String {
    title.components(separatedBy: " · ").first ?? title
  }
}

/// A banner's time on the closed island: its color traces the island's edge as the seconds pass,
/// down both sides from the top and meeting in the middle of the bottom.
private struct BannerTime: View {
  let color: Color
  let shownAt: Date
  let ear: CGFloat
  let radius: CGFloat
  let attached: Bool
  @State private var elapsed = 0.0

  /// How much of a banner's time has passed, from 0 to 1.
  static func elapsed(since shownAt: Date) -> Double {
    1 - remaining(since: shownAt) / IslandStore.bannerSeconds
  }

  static func remaining(since shownAt: Date) -> Double {
    max(0, IslandStore.bannerSeconds - Date().timeIntervalSince(shownAt))
  }

  var body: some View {
    let edge = IslandEdge(ear: ear, radius: radius, attached: attached)
      .trim(from: 0, to: elapsed)
      // Twice the width shows, as the island clips the outer half.
      .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    ZStack {
      edge
      edge.scaleEffect(x: -1)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onAppear {
      elapsed = Self.elapsed(since: shownAt)
      withAnimation(.linear(duration: Self.remaining(since: shownAt))) { elapsed = 1 }
    }
  }
}

// MARK: - Activity row

/// The open island's row for what happened: a banner for its 5 seconds, else the inbox of
/// notifications not yet dismissed. It's there only while it has one to show.
private struct ActivityRow: View {
  let store: IslandStore

  var body: some View {
    let inbox = store.inbox
    ZStack {
      if let event = store.recentEvent {
        RowBanner(
          event: event, shownAt: store.bannerShownAt, timer: store.settings.bannerTimer
        )
        .id(event.id)
        .transition(.liveTurn)
      } else if !inbox.isEmpty {
        ActivityInbox(store: store, items: inbox).transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity)
    .clipped()
  }

}

/// A banner in the activity row: what you'd do next on the right, and a bar underneath that
/// fills over its 5 seconds. A click does that next thing.
private struct RowBanner: View {
  let event: IslandEvent
  let shownAt: Date
  /// Shows the bar; without it, the bar's room stays empty so the row keeps its layout.
  let timer: Bool
  /// How much of its time has passed, from 0 to 1.
  @State private var elapsed = 0.0

  var body: some View {
    Button {
      NSWorkspace.shared.open(destination)
    } label: {
      VStack(spacing: 6) {
        HStack(spacing: 11) {
          GlyphView(glyph: event.kind.eventGlyph, size: 16)
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(Circle().fill(color.opacity(0.18)))
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(title).font(.system(size: 13, weight: .semibold))
              Text(event.reference).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
          }
          .lineLimit(1)
          Spacer(minLength: 6)
          Text(action).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.15)))
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.06))
            Capsule().fill(color.opacity(0.7)).frame(width: proxy.size.width * elapsed)
          }
        }
        .frame(height: 2)
        .padding(.leading, 43)
        .opacity(timer ? 1 : 0)
      }
      .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onAppear {
      // Picks up where the banner is in its time, if it was already showing.
      elapsed = BannerTime.elapsed(since: shownAt)
      withAnimation(.linear(duration: BannerTime.remaining(since: shownAt))) { elapsed = 1 }
    }
    .accessibilityLabel("\(title): \(event.detail)")
    .accessibilityHint(action)
  }

  private var color: Color { event.kind.color }

  /// "Checks failed: unit" when the failing checks are known.
  private var title: String {
    guard event.kind == .failed, let note = event.note else { return event.kind.eventTitle }
    return "\(event.kind.eventTitle): \(note)"
  }

  private var detail: String {
    guard event.kind != .failed, let note = event.note else { return event.detail }
    return "\(note) · \(event.detail)"
  }

  private var action: String {
    switch event.kind {
    case .failed: "See checks"
    case .mergeFailed: "See why"
    case .previewReady: "Open preview"
    case .review: "Review"
    case .ready: "Merge"
    case .draft: "View draft"
    default: "View PR"
    }
  }

  /// A failure opens the PR's checks and a review request its changes; the rest open the PR,
  /// or the preview.
  private var destination: URL {
    switch event.kind {
    case .failed: event.url.appending(path: "checks")
    case .review: event.url.appending(path: "files")
    default: event.url
    }
  }
}

/// Dismisses the notification in front. Like Notification Center, resting on it while there are
/// more turns it into "Clear all", so a quick click never clears everything.
private struct DismissButton: View {
  let count: Int
  let label: String
  /// Shows "Clear all" without the wait, for a tour.
  var shows = false
  let dismiss: () -> Void
  let clearAll: () -> Void
  @State private var hovered = false
  @State private var clears = false

  var body: some View {
    Button {
      if clears { clearAll() } else { dismiss() }
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "xmark").font(.system(size: clears ? 9 : 10, weight: .bold))
        if clears {
          Text(verbatim: "Clear all \(count)").font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .fixedSize()
            .transition(.opacity)
        }
      }
      .foregroundStyle(.white.opacity(clears ? 0.75 : 0.5))
      .padding(.horizontal, clears ? 10 : 0)
      .frame(minWidth: 24, minHeight: 24)
      .background(Capsule().fill(.white.opacity(clears ? 0.14 : 0.08)))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .onHover { inside in
      hovered = inside
      if !inside { withAnimation(Motion.snappy) { clears = false } }
    }
    .task(id: hovered) {
      guard hovered, count > 1 else { return }
      try? await Task.sleep(for: .seconds(0.6))
      if !Task.isCancelled, hovered { withAnimation(Motion.snappy) { clears = true } }
    }
    .onChange(of: count) { if count < 2 { clears = false } }
    .onChange(of: shows) { withAnimation(Motion.snappy) { clears = shows && count > 1 } }
    .hint(clears ? "Clear all notifications" : "Dismiss")
    .accessibilityLabel(clears ? "Clear all \(count) notifications" : "Dismiss \(label)")
    .accessibilityAction(named: "Clear all") { clearAll() }
  }
}

/// The open island's inbox for quiet moments: notifications you haven't dismissed, stacked
/// newest in front, with a count of how many. The one in front opens with a click, or goes with
/// its ✕, and the next comes forward.
private struct ActivityInbox: View {
  let store: IslandStore
  let items: [IslandEvent]

  var body: some View {
    HStack(spacing: 11) {
      stack(Array(items.prefix(3)))
        .overlay(alignment: .topTrailing) {
          if items.count > 1 {
            Text(verbatim: "\(items.count)")
              .font(.system(size: 10.5, weight: .bold)).monospacedDigit()
              .foregroundStyle(.white.opacity(0.9))
              .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15)
              .background(Capsule().fill(Color(white: 0.3)))
              .overlay(Capsule().strokeBorder(.black, lineWidth: 1.5))
              .contentTransition(.numericText(value: Double(items.count)))
              .offset(x: 5, y: -4)
          }
        }
        .accessibilityHidden(true)
      if let event = items.first {
        card(event)
          .id(event.id)
          .transition(.liveTurn)
        DismissButton(
          count: items.count, label: "\(event.kind.eventTitle), \(event.reference)",
          shows: store.tourClearAll, dismiss: { store.dismiss(event) },
          clearAll: { store.dismissAll() })
      }
    }
    .padding(.leading, items.count > 1 ? 30 : 10).padding(.trailing, 10)
    .padding(.top, 6).padding(.bottom, 10)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(items.count) unread")
  }

  /// The one in front and up to two behind it, peeking out to the left.
  private func stack(_ events: [IslandEvent]) -> some View {
    ZStack {
      ForEach(Array(events.enumerated()).reversed(), id: \.element.id) { depth, event in
        let color = event.kind.color
        GlyphView(glyph: event.kind.eventGlyph, size: 16)
          .foregroundStyle(color.opacity(depth == 0 ? 0.9 : 0.75))
          .frame(width: 32, height: 32)
          .background(Circle().fill(color.opacity(0.2)))
          // Opaque underneath, so the circles behind don't show through.
          .background(Circle().fill(Color(white: 0.05)))
          .overlay(Circle().strokeBorder(.black, lineWidth: 2))
          .scaleEffect(1 - 0.12 * CGFloat(depth))
          .offset(x: -12 * CGFloat(depth))
          .opacity(1 - 0.2 * Double(depth))
          .zIndex(-Double(depth))
          .transition(
            .asymmetric(insertion: .opacity, removal: .scale(scale: 1.2).combined(with: .opacity)))
      }
    }
    .frame(width: 32, height: 32)
  }

  /// Opening a notification counts as reading it, so it leaves the inbox too.
  private func card(_ event: IslandEvent) -> some View {
    Button {
      NSWorkspace.shared.open(event.url)
      store.dismiss(event)
    } label: {
      HStack(spacing: 11) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(event.kind.eventTitle).font(.system(size: 13, weight: .semibold))
              .foregroundStyle(.white.opacity(0.85))
            Text(event.reference).font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
          }
          Text(event.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1)
        Spacer(minLength: 6)
        Text(
          Format.age(event.occurredAt) + (Format.age(event.occurredAt) == "now" ? "" : " ago")
        )
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.5))
        .fixedSize()
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      "\(event.kind.eventTitle), \(Format.age(event.occurredAt)): \(event.detail)"
    )
    .accessibilityHint("Opens the pull request on GitHub and dismisses it")
  }
}

// MARK: - Expanded

private struct ExpandedIsland: View {
  @Bindable var store: IslandStore
  let metrics: IslandMetrics
  @Binding var contentHeight: CGFloat
  /// The open dropdown's frame, and whether the pointer has left it and its control.
  @State private var dropdownFrame: CGRect = .zero
  @State private var pointerLeftDropdown = false

  static let headerHeight: CGFloat = 54
  static let filterBarHeight: CGFloat = 36
  static let footerHeight: CGFloat = 38
  /// Setup's buttons are taller than the footer's icons and need room to clear the
  /// island's rounded bottom corners.
  static let onboardingFooterHeight: CGFloat = 46

  static func footerHeight(_ store: IslandStore) -> CGFloat {
    store.showingTour ? onboardingFooterHeight : footerHeight
  }

  static let activityHeight: CGFloat = 50

  /// How tall the island may grow: settings grow with the screen, so more of them shows at
  /// once; the rest stop at the usual height and scroll.
  static func maxHeight(_ metrics: IslandMetrics, store: IslandStore) -> CGFloat {
    store.showingSettings ? metrics.maxTallHeight : metrics.maxExpandedHeight
  }

  static func chromeHeight(_ metrics: IslandMetrics, store: IslandStore) -> CGFloat {
    topInset(metrics, store: store) + headerHeight + (showsActivity(store) ? activityHeight : 0)
      + (showsFilterBar(store) ? filterBarHeight : 0)
      + footerHeight(store) + 1
  }

  /// While there's a notification or anything in the inbox. Settings and setup have their own
  /// layout, without the row.
  static func showsActivity(_ store: IslandStore) -> Bool {
    !store.showingSettings && !store.showingTour
      && (store.recentEvent != nil || !store.inbox.isEmpty)
  }

  /// State filters belong to Activity, in both layouts.
  static func showsFilterBar(_ store: IslandStore) -> Bool {
    !store.showingSettings && !store.showingTour
      && store.detailsPullRequest == nil && store.sharing == nil
  }

  /// Clears the notch, with the live bar beside it. A notch leaves room for the bar either way,
  /// so the bar coming or going moves nothing.
  static func topInset(_ metrics: IslandMetrics, store: IslandStore) -> CGFloat {
    metrics.hasNotch
      ? max(metrics.notchHeight + 4, metrics.closedHeight)
      : store.isLive ? metrics.closedHeight : 10
  }

  private var contentID: String {
    if store.showingOnboarding { return "onboarding" }
    if store.whatsNew != nil { return "whats-new" }
    if store.showingSettings { return "settings" }
    if let sharing = store.sharing { return "share-\(sharing.anchor.id)" }
    return store.detailsPullRequest.map { "pr-\($0.id)" } ?? "activity"
  }

  var body: some View {
    let activity = Self.showsActivity(store)
    let inset = Self.topInset(metrics, store: store)
    let page = contentID
    // Outgoing pages can still measure while fading out. Only the current page can resize us.
    let pageHeight = Binding(
      get: { contentHeight },
      set: { if contentID == page { contentHeight = $0 } })
    VStack(spacing: 0) {
      if activity {
        // As wide as the default island at most, centered under the notch, so a wide board or
        // PR page doesn't spread a notification across the screen.
        ActivityRow(store: store)
          .frame(maxWidth: metrics.expandedWidth - 44)
          .frame(maxWidth: .infinity)
          .padding(.horizontal, 22)
          .padding(.top, inset)
          .frame(height: inset + Self.activityHeight, alignment: .bottom)
          .transition(.opacity)
      }
      header
        .padding(.top, activity ? 0 : inset)
        .frame(height: (activity ? 0 : inset) + Self.headerHeight, alignment: .bottom)
      if Self.showsFilterBar(store) {
        StateFilterBar(store: store)
          .padding(.horizontal, 28)
          .frame(height: Self.filterBarHeight, alignment: .top)
          .transition(.opacity)
      }
      Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 28)
      Group {
        if store.showingOnboarding {
          OnboardingView(store: store, contentHeight: pageHeight)
        } else if store.whatsNew != nil {
          WhatsNewView(store: store, contentHeight: pageHeight)
        } else if store.showingSettings {
          SettingsView(store: store, contentHeight: pageHeight)
        } else if store.sharing != nil {
          ShareView(store: store, contentHeight: pageHeight)
        } else if let pr = store.detailsPullRequest {
          PRDetailsView(store: store, pr: pr, contentHeight: pageHeight)
        } else {
          ActivityView(store: store, contentHeight: pageHeight)
        }
      }
      .id(page)
      .transition(.opacity.animation(.easeOut(duration: 0.12)))
      .frame(maxHeight: .infinity, alignment: .top)
      Group {
        if store.showingOnboarding {
          OnboardingFooter(store: store)
        } else if store.whatsNew != nil {
          WhatsNewFooter(store: store)
        } else {
          footer
        }
      }
      .frame(height: Self.footerHeight(store))
    }
    .environment(
      \.activityHeightLimit,
      Self.maxHeight(metrics, store: store) - Self.chromeHeight(metrics, store: store)
    )
    .overlayPreferenceValue(RepositoryButtonBounds.self) { anchor in
      GeometryReader { proxy in
        if Self.showsRepositoryPicker(store), let anchor {
          let button = proxy[anchor]
          ZStack(alignment: .topLeading) {
            // A click anywhere else closes the picker without acting on what's under it.
            Color.black.opacity(0.001).contentShape(Rectangle())
              .onTapGesture { withAnimation(Motion.snappy) { store.repositoryPickerOpen = false } }
            RepositoryPicker(store: store)
              .offset(
                x: min(max(button.minX, 12), proxy.size.width - RepositoryPicker.width - 12),
                y: button.maxY + 6)
          }
          .transition(.opacity)
        }
      }
    }
    .overlay {
      GeometryReader { proxy in
        if let dropdown = store.dropdown {
          let placement = dropdown.placement
          let size = proxy.size
          ZStack(alignment: .topLeading) {
            // A click anywhere else closes the dropdown without acting on what's under it.
            Color.black.opacity(0.001).contentShape(Rectangle())
              .onTapGesture { withAnimation(Motion.snappy) { store.dropdown = nil } }
              // One opened by hovering closes when the pointer leaves its control and the list.
              // The gap between them counts as inside, so moving across it keeps it open.
              .onContinuousHover(coordinateSpace: .named(Dropdown.space)) { phase in
                guard dropdown.closesOnUnhover, case .active(let point) = phase else { return }
                let inside = dropdown.anchor.union(dropdownFrame).insetBy(dx: -6, dy: -6)
                pointerLeftDropdown = !inside.contains(point)
              }
            DropdownMenu(dropdown: dropdown) {
              withAnimation(Motion.snappy) { store.dropdown = nil }
            }
            .onGeometryChange(for: CGRect.self) {
              $0.frame(in: .named(Dropdown.space))
            } action: {
              dropdownFrame = $0
            }
            // Placed by its own size, so it lines up with its control however wide it is.
            .alignmentGuide(.leading) { -placement.x(width: $0.width, in: size) }
            .alignmentGuide(.top) { -placement.y(height: $0.height, in: size) }
            .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
          }
          .transition(.opacity)
          .task(id: pointerLeftDropdown) {
            guard pointerLeftDropdown else { return }
            do { try await Task.sleep(for: .seconds(0.2)) } catch { return }
            withAnimation(Motion.snappy) { store.dropdown = nil }
          }
          .onDisappear { pointerLeftDropdown = false }
        }
      }
    }
    .coordinateSpace(.named(Dropdown.space))
    .environment(store)
  }

  /// The picker belongs to Activity; leaving it hides the picker.
  static func showsRepositoryPicker(_ store: IslandStore) -> Bool {
    store.repositoryPickerOpen && showsFilterBar(store)
  }

  /// Content height the island needs so the open picker isn't cut off by its bottom edge.
  static func repositoryPickerHeight(_ store: IslandStore) -> CGFloat {
    guard showsRepositoryPicker(store) else { return 0 }
    return RepositoryPicker.height(repositories: store.repositoryChoices.count) - 60
  }

  @ViewBuilder private var header: some View {
    if store.showingOnboarding {
      HStack(spacing: 10) {
        Text("Set up GitIsle").font(.system(size: 14, weight: .semibold))
        Spacer()
        OnboardingProgress(step: store.onboardingStep)
      }
      .padding(.horizontal, 28)
      .frame(height: Self.headerHeight)
    } else if let tour = store.whatsNew {
      WhatsNewHeader(tour: tour)
        .padding(.horizontal, 28)
        .frame(height: Self.headerHeight)
    } else if store.showingSettings {
      HStack(spacing: 10) {
        FooterButton(glyph: nil, systemImage: "chevron.left", label: "Back") {
          withAnimation(Motion.snappy) { store.showingSettings = false }
        }
        Text("Settings").font(.system(size: 14, weight: .semibold))
        Spacer()
      }
      .padding(.horizontal, 22)
      .frame(height: Self.headerHeight)
    } else if let sharing = store.sharing {
      HStack(spacing: 10) {
        FooterButton(glyph: nil, systemImage: "chevron.left", label: "Back") { store.shareBack() }
        Text(sharing.heading).font(.system(size: 14, weight: .semibold))
        Spacer()
        RepoAvatar(url: sharing.anchor.ownerAvatar, size: 18)
        let owner = sharing.anchor.repository.split(separator: "/").first.map { "\($0)/" } ?? ""
        let name =
          sharing.anchor.repository.split(separator: "/").last.map(String.init)
          ?? sharing.anchor.repository
        (Text(verbatim: owner).foregroundStyle(.white.opacity(0.5)) + Text(verbatim: name))
          .font(.system(size: 13, weight: .medium)).lineLimit(1)
        FooterButton(glyph: nil, systemImage: "xmark", label: "Close") { store.closeSharing() }
      }
      .padding(.horizontal, 22)
      .frame(height: Self.headerHeight)
    } else if let pr = store.detailsPullRequest {
      HStack(spacing: 10) {
        FooterButton(glyph: nil, systemImage: "chevron.left", label: "Back") {
          withAnimation(Motion.snappy) { store.closeDetails() }
        }
        RepoAvatar(url: pr.ownerAvatar, size: 20)
        let owner = pr.repository.split(separator: "/").first.map { "\($0)/" } ?? ""
        let name = pr.repository.split(separator: "/").last.map(String.init) ?? pr.repository
        (Text(verbatim: owner).foregroundStyle(.white.opacity(0.5)) + Text(verbatim: name))
          .font(.system(size: 14, weight: .semibold)).lineLimit(1)
        PRStateMenu(store: store, pr: pr)
        Spacer()
        HStack(spacing: 4) {
          ShareButton(store: store, pr: pr)
          PreviewButton(
            previews: store.pullRequestDetails[pr.id]?.previews ?? pr.previews ?? [])
          FooterButton(glyph: .github, label: "Open on GitHub") {
            NSWorkspace.shared.open(pr.url)
          }
        }
      }
      .padding(.leading, 22).padding(.trailing, 22)
      .frame(height: Self.headerHeight)
    } else {
      activityHeader
    }
  }

  private var activityHeader: some View {
    HStack(spacing: 8) {
      Text("Activity").font(.system(size: 14, weight: .semibold))
      Spacer(minLength: 8)
      RepositoryButton(store: store)
      PillPicker(
        options: ActivityWindow.allCases.map { ($0, $0.label) },
        selection: $store.activityWindow, fontSize: 11
      )
      .hint("Date range")
      if store.activityLayout == .list { GraphToggle(on: $store.listGraph) }
      LayoutToggle(layout: $store.activityLayout)
    }
    .padding(.horizontal, 28)
    .frame(height: Self.headerHeight)
  }

  /// Refresh sits with the status it updates; settings and app updates sit on the right.
  private var footer: some View {
    let refreshing = store.githubRefreshing
    return HStack(spacing: 4) {
      FooterButton(glyph: .sync, label: "Refresh", spinning: refreshing) {
        Task { await store.refreshGitHub() }
      }
      .disabled(refreshing || store.isDemo)
      status.font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
      Spacer()
      if let budget = store.githubBudget
        ?? (store.isDemo ? RateBudget(remaining: 3620, resetAt: Date() + 1380) : nil)
      {
        QuotaBar(budget: budget).padding(.trailing, 6)
      }
      FooterButton(glyph: .gear, label: "GitIsle settings") {
        withAnimation(Motion.snappy) { store.showingSettings.toggle() }
      }
      if let release = store.updater.available {
        FooterButton(
          glyph: .download, label: "Update to GitIsle \(release.version)", tint: Palette.update
        ) {
          if !store.isDemo { store.updater.install() }
        }
        .disabled(store.updater.installing)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 18)
    .animation(Motion.snappy, value: store.updater.available)
  }

  @ViewBuilder private var status: some View {
    if let note = store.footerNote {
      Text(note).foregroundStyle(.white.opacity(0.75))
    } else if let release = store.updater.available, store.updater.installing {
      Text("Updating to \(release.version)…")
    } else if let error = store.updater.error {
      Text(error).foregroundStyle(Palette.failed)
    } else if store.isDemo {
      // Marketing captures can relabel the example data, for example "Updated just now".
      Text(ProcessInfo.processInfo.environment["GITISLE_PREVIEW_LABEL"] ?? "Example data")
    } else if let github = store.github {
      let age = github.fetchedAt.formatted(.relative(presentation: .named))
      Text(store.cached ? "Cached · \(age)" : "Updated \(age)")
    } else {
      Text("Waiting for GitHub")
    }
  }
}

/// How much of GitHub's hourly budget is left: a thin bar that empties as points go, grey
/// turning amber and then red. Hovering explains it beside the bar.
private struct QuotaBar: View {
  let budget: RateBudget
  @State private var hovered = false

  /// Grey while most of the hour is left, turning amber as it empties and red near the end,
  /// blended in between so the colour moves with every point spent.
  static func color(left: Double) -> Color {
    let grey = NSColor(white: 1, alpha: 0.45)
    let stops: [(at: Double, color: NSColor)] = [
      (0.05, NSColor(Palette.failed)), (0.4, NSColor(Palette.merging)), (0.8, grey),
    ]
    guard left > stops[0].at else { return Palette.failed }
    for (low, high) in zip(stops, stops.dropFirst()) where left <= high.at {
      let mix = (left - low.at) / (high.at - low.at)
      return Color(low.color.blended(withFraction: mix, of: high.color) ?? high.color)
    }
    return Color(grey)
  }

  var body: some View {
    // What's left: full at the start of the hour, emptying as points go.
    let left = 1 - budget.used
    let color = Self.color(left: left)
    Capsule().fill(.white.opacity(hovered ? 0.16 : 0.1))
      .frame(width: 44, height: 5)
      .overlay(alignment: .leading) {
        Capsule().fill(color).frame(width: max(left > 0 ? 3 : 0, 44 * left), height: 5)
      }
      .padding(.vertical, 8).padding(.horizontal, 4)
      .contentShape(Rectangle())
      // Hovering explains it beside the bar: what it counts, and when it starts over.
      // Its bottom lines up with the bar's, so it grows upward and stays inside the island.
      .overlay(alignment: .bottomTrailing) {
        if hovered {
          QuotaTip(budget: budget)
            .fixedSize()
            .offset(x: -60, y: 2)
            .transition(.opacity.combined(with: .offset(x: 4)))
            .allowsHitTesting(false)
        }
      }
      .smoothHover($hovered)
      .animation(Motion.hover, value: left)
      .accessibilityElement()
      .accessibilityLabel("GitHub API quota")
      .accessibilityValue(
        "\(budget.remaining) of \(budget.limit) points left, resets \(QuotaTip.reset(budget))")
  }
}

/// What the quota bar counts, how much is left, and when GitHub starts the hour over.
private struct QuotaTip: View {
  let budget: RateBudget

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { _ in
      VStack(alignment: .leading, spacing: 3) {
        Text("GitHub API quota").font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.white.opacity(0.9))
        Text(
          "\(budget.remaining.formatted()) of \(budget.limit.formatted()) points left this hour"
        )
        Text("Resets \(Self.reset(budget))")
      }
      .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
      .padding(.horizontal, 9).padding(.vertical, 7)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.popover))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline)
      )
      .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
    }
  }

  /// "in 23 min at 10:41", or "now" once the hour is up.
  static func reset(_ budget: RateBudget, now: Date = Date()) -> String {
    let minutes = Int((budget.resetAt.timeIntervalSince(now) / 60).rounded(.up))
    guard minutes > 0 else { return "now" }
    let time = budget.resetAt.formatted(date: .omitted, time: .shortened)
    return "in \(minutes) min, at \(time)"
  }
}

/// Opens the repository picker, and says which repositories the island is limited to.
private struct RepositoryButton: View {
  @Bindable var store: IslandStore
  @State private var hovered = false

  var body: some View {
    let filter = store.repositoryFilter
    Button {
      withAnimation(Motion.snappy) { store.repositoryPickerOpen.toggle() }
    } label: {
      HStack(spacing: 6) {
        if filter.count == 1, let selected = filter.first {
          RepoAvatar(
            url: store.repositoryChoices.first { $0.name == selected }?.avatar, size: 14)
          Text(verbatim: selected.split(separator: "/").last.map(String.init) ?? selected)
            .lineLimit(1).frame(maxWidth: 110, alignment: .leading)
        } else {
          GlyphView(glyph: .repo, size: 13)
          Text(filter.isEmpty ? "All repos" : "\(filter.count) repos")
        }
        GlyphView(glyph: .chevronDown, size: 11).foregroundStyle(.white.opacity(0.5))
          .rotationEffect(.degrees(store.repositoryPickerOpen ? 180 : 0))
      }
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(.white.opacity(filter.isEmpty ? 0.6 : 0.95))
      .padding(.horizontal, 10).padding(.vertical, 5)
      .background(
        Capsule().fill(
          .white.opacity(
            filter.isEmpty && !store.repositoryPickerOpen ? (hovered ? 0.1 : 0.06) : 0.14))
      )
      .contentShape(Capsule())
    }
    .buttonStyle(.plain).fixedSize()
    .smoothHover($hovered)
    .anchorPreference(key: RepositoryButtonBounds.self, value: .bounds) { $0 }
    .accessibilityLabel("Repository filter")
    .accessibilityValue(
      filter.isEmpty ? "All repositories" : filter.sorted().joined(separator: ", "))
  }
}

/// Where the repository button sits, so the picker opens right under it.
struct RepositoryButtonBounds: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

/// Limits the island to some repositories. Each row toggles one, so several can be chosen;
/// the list scrolls past `maxRows`.
struct RepositoryPicker: View {
  let store: IslandStore

  static let rowHeight: CGFloat = 30
  static let maxRows = 7
  static let width: CGFloat = 270
  static let padding: CGFloat = 6

  /// The picker's height for this many repositories.
  static func height(repositories: Int) -> CGFloat {
    padding * 2 + rowHeight + 9 + CGFloat(min(max(repositories, 1), maxRows)) * rowHeight
  }

  var body: some View {
    VStack(spacing: 0) {
      PickerRow(selected: store.repositoryFilter.isEmpty) {
        GlyphView(glyph: .repo, size: 14).frame(width: 16)
        Text("All repositories")
      } action: {
        store.repositoryFilter = []
      }
      Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4)
      IslandScroll {
        VStack(spacing: 0) {
          ForEach(store.repositoryChoices, id: \.name) { choice in
            PickerRow(selected: store.repositoryFilter.contains(choice.name)) {
              RepoAvatar(url: choice.avatar, size: 16)
              (Text(verbatim: owner(choice.name)).foregroundStyle(.white.opacity(0.45))
                + Text(verbatim: name(choice.name)))
                .lineLimit(1).truncationMode(.middle)
            } action: {
              if store.repositoryFilter.remove(choice.name) == nil {
                store.repositoryFilter.insert(choice.name)
              }
            }
          }
        }
      }
      .frame(
        height: CGFloat(min(max(store.repositoryChoices.count, 1), Self.maxRows)) * Self.rowHeight
      )
    }
    .padding(Self.padding)
    .frame(width: Self.width)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.popover))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline)
    )
    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Repositories")
  }

  private func owner(_ repository: String) -> String {
    repository.split(separator: "/").first.map { "\($0)/" } ?? ""
  }

  private func name(_ repository: String) -> String {
    repository.split(separator: "/").last.map(String.init) ?? repository
  }
}

struct PickerRow<Label: View>: View {
  let selected: Bool
  /// Keeps room for the checkmark, for rows that show a choice.
  var checkable = true
  /// A row that acts only once held down: it fills with this colour from left to right while
  /// pressed, and empties again if let go early.
  var holdTint: Color?
  @ViewBuilder let label: Label
  let action: () -> Void
  @State private var hovered = false
  @State private var held: CGFloat = 0
  @State private var done = false

  static var holdDuration: Double { 0.9 }

  var body: some View {
    if let holdTint {
      row
        .background(alignment: .leading) {
          GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .fill(holdTint.opacity(0.35))
              .frame(width: proxy.size.width * held)
          }
        }
        .onLongPressGesture(minimumDuration: Self.holdDuration, maximumDistance: 40) {
          done = true
          action()
        } onPressingChanged: { pressing in
          if pressing {
            done = false
            withAnimation(.linear(duration: Self.holdDuration)) { held = 1 }
          } else if !done {
            withAnimation(.easeOut(duration: 0.2)) { held = 0 }
          }
        }
        .smoothHover($hovered)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Press and hold")
        .accessibilityAction { action() }
    } else {
      Button(action: action) { row }
        .buttonStyle(.plain)
        .smoothHover($hovered)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
  }

  private var row: some View {
    HStack(spacing: 9) {
      label
      Spacer(minLength: checkable ? 8 : 0)
      if checkable {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
          .opacity(selected ? 1 : 0)
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(.white.opacity(selected ? 1 : 0.8))
    .padding(.horizontal, 8)
    .frame(height: RepositoryPicker.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous).fill(
        .white.opacity(hovered ? 0.08 : 0))
    )
    .contentShape(Rectangle())
  }
}

/// Shows the list as a commit graph, or not.
private struct GraphToggle: View {
  @Binding var on: Bool
  @State private var hovered = false

  var body: some View {
    Button {
      withAnimation(Motion.snappy) { on.toggle() }
    } label: {
      GlyphView(glyph: .branch, size: 13)
        .foregroundStyle(.white.opacity(on ? 1 : hovered ? 0.75 : 0.5))
        .frame(width: 32, height: 26)
        .background(Capsule().fill(.white.opacity(on ? 0.14 : hovered ? 0.08 : 0)))
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.06)))
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(on ? "Hide branches" : "Show branches")
    .accessibilityLabel("Branches")
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Switches Activity between the repository list and the state board.
private struct LayoutToggle: View {
  @Binding var layout: IslandStore.ActivityLayout
  @Namespace private var namespace

  var body: some View {
    HStack(spacing: 0) {
      ForEach(
        [(IslandStore.ActivityLayout.list, Glyph.list, "List"), (.board, .board, "Board")],
        id: \.0
      ) { option, glyph, label in
        let selected = option == layout
        Button {
          withAnimation(Motion.morph) { layout = option }
        } label: {
          GlyphView(glyph: glyph, size: 13)
            .foregroundStyle(.white.opacity(selected ? 1 : 0.5))
            .frame(width: 32, height: 26)
            .background {
              if selected {
                Capsule().fill(.white.opacity(0.14))
                  .matchedGeometryEffect(id: "layout", in: namespace)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hint(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(2)
    .background(Capsule().fill(.white.opacity(0.06)))
  }
}

struct FooterButton: View {
  let glyph: Glyph?
  var systemImage = "chevron.up"
  let label: String
  var spinning = false
  /// Colors the button to stand out, for something waiting on you.
  var tint: Color?
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      Group {
        if let glyph, spinning {
          // Each turn ends where the next starts, so stopping never rewinds the glyph.
          GlyphView(glyph: glyph, size: 13)
            .phaseAnimator([0.0, 1.0]) { view, turn in
              view.rotationEffect(.degrees(turn * 360))
            } animation: { turn in
              turn == 1 ? .linear(duration: 0.9) : nil
            }
        } else if let glyph {
          GlyphView(glyph: glyph, size: 13)
        } else {
          Image(systemName: systemImage).font(.system(size: 12, weight: .semibold))
        }
      }
      .frame(width: 30, height: 28)
      .background(
        RoundedRectangle(cornerRadius: 6).fill(
          tint.map { $0.opacity(hovered ? 0.3 : 0.18) } ?? .white.opacity(hovered ? 0.08 : 0))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(tint ?? .white.opacity(hovered ? 0.9 : 0.55))
    .smoothHover($hovered)
    .hint(label)
    .accessibilityLabel(label)
  }
}

/// Shares a PR: its own card, a card of a group of merged PRs from its repository, or its
/// link.
private struct ShareButton: View {
  let store: IslandStore
  let pr: PullRequest

  var body: some View {
    DropdownButton(id: "pr-share-\(pr.id)", maxWidth: 300, trailing: true) {
      [
        Dropdown.Section(
          id: "card", title: nil,
          items: [
            Dropdown.Item(id: "one", title: "Share this PR", systemImage: "rectangle") {
              store.startSharing(pr, several: false)
            },
            Dropdown.Item(
              id: "group", title: "Share group", systemImage: "rectangle.stack",
              enabled: pr.mergedAt != nil,
              hint: pr.mergedAt == nil ? "Only merged PRs can be shared as a group" : nil
            ) {
              store.startSharing(pr, several: true)
            },
          ]),
        Dropdown.Section(
          id: "more", title: nil,
          items: [
            Dropdown.Item(id: "link", title: "Copy link", systemImage: "link") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(pr.url.absoluteString, forType: .string)
            }
          ]),
      ]
    } label: {
      WhenOpen { open in
        Image(systemName: "square.and.arrow.up").font(.system(size: 12, weight: .semibold))
          .frame(width: 30, height: 28)
          .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(open ? 0.08 : 0)))
          .foregroundStyle(.white.opacity(open ? 0.9 : 0.55))
      }
    }
    .hint("Share")
    .accessibilityLabel("Share")
  }
}

/// Opens the PR's preview deploy. A dot shows its state: green ready, amber building, red
/// failed. Several projects open as a dropdown.
private struct PreviewButton: View {
  let previews: [PreviewDeploy]

  var body: some View {
    if let first = previews.first {
      Group {
        if previews.count == 1 {
          FooterButton(glyph: .globe, label: label(first)) {
            if let url = first.url { NSWorkspace.shared.open(url) }
          }
          .disabled(first.url == nil)
        } else {
          DropdownButton(id: "pr-previews", trailing: true, opensOnHover: true) {
            [
              Dropdown.Section(
                id: "previews", title: nil,
                items: previews.map { preview in
                  Dropdown.Item(
                    id: preview.name, title: label(preview), glyph: .globe,
                    enabled: preview.url != nil
                  ) {
                    if let url = preview.url { NSWorkspace.shared.open(url) }
                  }
                })
            ]
          } label: {
            WhenOpen { open in
              GlyphView(glyph: .globe, size: 13)
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(open ? 0.08 : 0)))
                .contentShape(Rectangle())
            }
          }
          .fixedSize()
          .foregroundStyle(.white.opacity(0.55))
          .hint("Previews")
        }
      }
      .overlay(alignment: .bottomTrailing) {
        Circle().fill(color(previews)).frame(width: 6, height: 6)
          .background(Circle().fill(.black).padding(-1.5))
          .offset(x: -5, y: -4)
          .allowsHitTesting(false)
      }
    }
  }

  private func label(_ preview: PreviewDeploy) -> String {
    switch preview.state {
    case .ready: "Open \(preview.name) preview"
    case .building: "\(preview.name) preview is building"
    case .failed: "\(preview.name) preview failed"
    }
  }

  /// Failed wins, then building, so the dot never hides a problem.
  private func color(_ previews: [PreviewDeploy]) -> Color {
    if previews.contains(where: { $0.state == .failed }) { return Palette.failed }
    if previews.contains(where: { $0.state == .building }) { return Palette.merging }
    return Palette.open
  }
}
