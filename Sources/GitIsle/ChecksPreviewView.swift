import AppKit
import IslandCore
import SwiftUI

extension View {
  /// Opens the checks by click or by briefly resting the pointer on their control.
  func checksControl(_ pr: PullRequest, queue: Bool, liveBar: Bool = false) -> some View {
    modifier(ChecksControl(pr: pr, queue: queue, liveBar: liveBar))
  }

  /// The badge belongs to the row's label. Its button sits above the row's own button.
  func prChecksControl(_ pr: PullRequest) -> some View {
    overlayPreferenceValue(CheckBadgeBounds.self) { anchor in
      GeometryReader { proxy in
        if let anchor {
          let rect = proxy[anchor].insetBy(dx: -2, dy: -3)
          Color.clear.frame(width: rect.width, height: rect.height)
            .checksControl(pr, queue: pr.queuePosition != nil && pr.queueChecks != nil)
            .position(x: rect.midX, y: rect.midY)
        }
      }
    }
  }
}

struct CheckBadgeBounds: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

/// The area outside a pinned checks preview's trigger. The trigger can still close it.
struct ChecksDismissArea: Shape {
  let anchor: CGRect

  func path(in rect: CGRect) -> Path {
    Path { path in
      path.addRect(rect)
      path.addRect(anchor.intersection(rect))
    }
  }
}

private struct ChecksControl: ViewModifier {
  let pr: PullRequest
  let queue: Bool
  let liveBar: Bool
  @Environment(IslandStore.self) private var store
  @State private var frame: CGRect = .zero

  private var preview: ChecksPreview {
    ChecksPreview(prID: pr.id, queue: queue, liveBar: liveBar, anchor: frame)
  }

  func body(content: Content) -> some View {
    Button {
      store.toggleChecks(preview, pr: pr)
    } label: {
      content.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named(ChecksPreview.space))
    } action: {
      frame = $0
      if store.checksPreview?.matches(preview) == true {
        store.checksPreview?.anchor = $0
      }
      openPending()
    }
    .onHover { inside in
      // The closed island opens on hover; the preview belongs to the open one.
      guard store.expanded else { return }
      store.hoverChecks(preview, pr: pr, inside: inside)
    }
    .onChange(of: store.pendingChecks) { openPending() }
    .onDisappear {
      if store.checksPreview?.matches(preview) == true { store.closeChecksPreview() }
    }
    .accessibilityLabel(
      queue ? "Merge queue checks for PR #\(pr.number)" : "Checks for PR #\(pr.number)"
    )
    .accessibilityHint("Shows the checks preview")
  }

  /// Opens the preview a tour asked for, once this ring is laid out.
  private func openPending() {
    guard liveBar, frame != .zero,
      store.pendingChecks == ChecksPreview.key(pr.id, queue: queue)
    else { return }
    store.pendingChecks = nil
    store.hoverChecks(preview, pr: pr, inside: true)
  }
}

/// The checks behind a ring: failures first, then what's running, then the rest, each with
/// how long it has taken. A click opens a check's log.
struct ChecksPopover: View {
  let store: IslandStore
  let preview: ChecksPreview

  static let width: CGFloat = 300
  /// More scroll, so the preview never covers too much of the island.
  static let rows = 10

  var body: some View {
    let checks = store.checkLists[preview.key]
    VStack(alignment: .leading, spacing: 0) {
      header(checks)
      if let checks, !checks.isEmpty {
        IslandScroll {
          VStack(spacing: 0) {
            ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
              CheckLine(check: check)
            }
          }
        }
        .frame(height: CGFloat(min(checks.count, Self.rows)) * CheckLine.height)
      } else {
        HStack(spacing: 8) {
          if checks == nil && !store.checkListErrors.contains(preview.key) {
            RunningRing(size: 11)
          }
          Text(
            store.checkListErrors.contains(preview.key)
              ? "Couldn't read the checks" : checks == nil ? "Reading the checks…" : "No checks"
          )
          .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
      }
      // The live bar has no room for the PR's preview, so its checks carry it.
      if preview.liveBar, !previews.isEmpty {
        Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4)
        ForEach(previews, id: \.name) { deploy in
          PreviewLine(preview: deploy, title: previews.count == 1 ? "Preview" : deploy.name)
        }
      }
    }
    .padding(Dropdown.padding)
    .frame(width: Self.width, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.popover))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline)
    )
    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    .onHover { store.hoverChecksPreview($0) }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(preview.queue ? "Merge queue checks" : "Checks")
  }

  /// The live PR's preview deploys, newest read first.
  private var previews: [PreviewDeploy] {
    guard let pr = store.livePullRequests.first(where: { $0.id == preview.prID }) else {
      return []
    }
    return store.pullRequestDetails[pr.id]?.previews ?? pr.previews ?? []
  }

  private func header(_ checks: [Check]?) -> some View {
    HStack(spacing: 6) {
      Text(preview.queue ? "Merge queue" : "Checks")
        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
      Spacer(minLength: 8)
      if !preview.queue, let checks,
        let pr = store.github?.pullRequests.first(where: {
          $0.id == preview.prID
        })
      {
        RerunFailedButton(store: store, pr: pr, checks: checks)
      }
      if let checks, !checks.isEmpty {
        let done = checks.count { $0.outcome != .running }
        Text("\(done) of \(checks.count) done")
          .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.white.opacity(0.35))
          .contentTransition(.numericText(value: Double(done)))
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 22)
  }
}

/// A preview deploy under the live bar's checks. The globe's colour gives its state, as on a
/// PR's row: blue ready, amber building, red failed. A ready one opens on click.
private struct PreviewLine: View {
  let preview: PreviewDeploy
  let title: String
  @State private var hovered = false

  var body: some View {
    Button {
      // Only a ready preview opens; one still building or failed shows its state instead.
      if openable, let url = preview.url { NSWorkspace.shared.open(url) }
    } label: {
      HStack(spacing: 9) {
        GlyphView(glyph: .globe, size: 12.5).foregroundStyle(color).frame(width: 14)
        Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
        Spacer(minLength: 8)
        trailing
      }
      .padding(.horizontal, 8)
      .frame(height: CheckLine.height)
      .background(
        RoundedRectangle(cornerRadius: 7).fill(.white.opacity(hovered && openable ? 0.07 : 0))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(help)
    .accessibilityLabel(help)
  }

  /// Where a ready preview goes; how long one has been deploying, counting up like a running
  /// check; or that it failed.
  @ViewBuilder private var trailing: some View {
    switch preview.state {
    case .ready:
      if let domain = preview.domain {
        Text(domain).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
          .foregroundStyle(.white.opacity(hovered ? 0.7 : 0.4))
      }
    case .building:
      if let since = preview.since {
        Text(since, style: .timer).font(.system(size: 12)).monospacedDigit()
          .foregroundStyle(Palette.merging.opacity(0.8)).fixedSize()
      }
    case .failed:
      Text("Failed").font(.system(size: 12)).foregroundStyle(Palette.failed)
    }
  }

  private var openable: Bool { preview.state == .ready && preview.url != nil }

  private var color: Color {
    switch preview.state {
    case .ready: Palette.update
    case .building: Palette.merging
    case .failed: Palette.failed
    }
  }

  private var help: String {
    switch preview.state {
    case .ready: "Open preview"
    case .building: "Preview deploying"
    case .failed: "Preview failed"
    }
  }
}

/// One check: its state, its job's name, and how long it ran or has been running.
private struct CheckLine: View {
  let check: Check
  @State private var hovered = false

  static let height: CGFloat = 26

  var body: some View {
    Button {
      if let url = check.url { NSWorkspace.shared.open(url) }
    } label: {
      HStack(spacing: 9) {
        Group {
          switch check.outcome {
          case .failed:
            GlyphView(glyph: .failFill, size: CheckIcon.size).foregroundStyle(Palette.failed)
          case .running: RunningRing(size: 12)
          case .passed:
            GlyphView(glyph: .checkFill, size: CheckIcon.size).foregroundStyle(Palette.open)
          case .skipped:
            Circle().stroke(.white.opacity(0.3), lineWidth: 1.5).frame(width: 11, height: 11)
          }
        }
        .frame(width: CheckIcon.size)
        Text(check.shortTitle).font(.system(size: 12))
          .foregroundStyle(.white.opacity(check.outcome == .skipped ? 0.45 : 0.9))
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 8)
        if check.outcome == .running, let started = check.startedAt {
          // Counts up on its own while it runs.
          Text(started, style: .timer).font(.system(size: 12)).monospacedDigit()
            .foregroundStyle(Palette.merging.opacity(0.8)).fixedSize()
        } else if let seconds = check.duration {
          Text(Format.duration(seconds)).font(.system(size: 12)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.4))
        }
      }
      .padding(.horizontal, 8)
      .frame(height: Self.height)
      .background(
        RoundedRectangle(cornerRadius: 7).fill(
          .white.opacity(hovered && check.url != nil ? 0.07 : 0))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(check.url == nil)
    .smoothHover($hovered)
    .hint(check.url == nil ? check.title : "Open log")
  }
}
