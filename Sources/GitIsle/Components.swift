import IslandCore
import SwiftUI

/// The island outline. Attached to a notch it flares into the top edge of the screen;
/// on other displays it floats as a rounded rectangle.
struct IslandShape: Shape {
  var ear: CGFloat
  var radius: CGFloat
  var attached: Bool

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(ear, radius) }
    set {
      ear = newValue.first
      radius = newValue.second
    }
  }

  func path(in rect: CGRect) -> Path {
    guard attached else {
      return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
    let ear = min(ear, rect.width / 4, rect.height / 2)
    let radius = max(0, min(radius, rect.height - ear, (rect.width - 2 * ear) / 2))
    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addQuadCurve(
      to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
      control: CGPoint(x: rect.minX + ear, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - radius))
    path.addCurve(
      to: CGPoint(x: rect.minX + ear + radius, y: rect.maxY),
      control1: CGPoint(x: rect.minX + ear, y: rect.maxY - radius * 0.45),
      control2: CGPoint(x: rect.minX + ear + radius * 0.45, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.maxX - ear - radius, y: rect.maxY))
    path.addCurve(
      to: CGPoint(x: rect.maxX - ear, y: rect.maxY - radius),
      control1: CGPoint(x: rect.maxX - ear - radius * 0.45, y: rect.maxY),
      control2: CGPoint(x: rect.maxX - ear, y: rect.maxY - radius * 0.45))
    path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
    path.addQuadCurve(
      to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - ear, y: rect.minY))
    path.closeSubpath()
    return path
  }
}

/// The left half of the island's visible edge, from where it meets the top of the screen down
/// to the middle of its bottom; mirrored, it is the right half. A detached island starts from
/// the middle of its top.
struct IslandEdge: Shape {
  var ear: CGFloat
  var radius: CGFloat
  var attached: Bool

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(ear, radius) }
    set {
      ear = newValue.first
      radius = newValue.second
    }
  }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard attached else {
      let radius = max(0, min(radius, rect.height / 2, rect.width / 2))
      path.move(to: CGPoint(x: rect.midX, y: rect.minY))
      path.addArc(
        tangent1End: CGPoint(x: rect.minX, y: rect.minY),
        tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
      path.addArc(
        tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
        tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
      path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
      return path
    }
    // The same curves as `IslandShape`'s left side, without its top along the screen's edge.
    let ear = min(ear, rect.width / 4, rect.height / 2)
    let radius = max(0, min(radius, rect.height - ear, (rect.width - 2 * ear) / 2))
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addQuadCurve(
      to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
      control: CGPoint(x: rect.minX + ear, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - radius))
    path.addCurve(
      to: CGPoint(x: rect.minX + ear + radius, y: rect.maxY),
      control1: CGPoint(x: rect.minX + ear, y: rect.maxY - radius * 0.45),
      control2: CGPoint(x: rect.minX + ear + radius * 0.45, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
    return path
  }
}

enum Palette {
  static let open = Color(red: 0.25, green: 0.73, blue: 0.31)
  static let draft = Color(red: 0.55, green: 0.58, blue: 0.62)
  static let merged = Color(red: 0.64, green: 0.44, blue: 0.97)
  static let merging = Color(red: 0.82, green: 0.60, blue: 0.13)
  static let failed = Color(red: 0.97, green: 0.32, blue: 0.29)
  static let attention = Color(red: 0.94, green: 0.62, blue: 0.27)
  static let update = Color(red: 0.24, green: 0.56, blue: 1.0)
  static let surface = Color.white.opacity(0.055)
  static let hairline = Color.white.opacity(0.09)
  /// Dropdowns and previews over the island: a shade off its black, edged with a hairline.
  static let popover = Color(white: 0.06)
}

/// How big a check's filled tick or cross is drawn, wherever it shows: its glyph is padded
/// inside its frame, where a check ring's stroke reaches past its own, so at 15pt it looks the
/// size of a 13pt ring.
enum CheckIcon {
  static let size: CGFloat = 15
}

enum Motion {
  /// Shape morphs between compact, banner, and expanded.
  static let morph = Animation.spring(response: 0.24, dampingFraction: 0.85)
  /// Shrinking must not overshoot: a bounce below the resting size exposes what is behind it.
  static let collapse = Animation.spring(response: 0.2, dampingFraction: 1)
  static let snappy = Animation.snappy(duration: 0.18)
  /// Every hover look fades in and out with this, so the island answers the pointer the same
  /// way everywhere.
  static let hover = Animation.easeOut(duration: 0.15)
}

extension View {
  /// Tracks the pointer for a hover look, eased with `Motion.hover` rather than switched.
  func smoothHover(_ hovered: Binding<Bool>) -> some View {
    onHover { inside in withAnimation(Motion.hover) { hovered.wrappedValue = inside } }
  }
}

extension AnyTransition {
  /// Content arrives after the shape has started growing and leaves before it shrinks.
  /// The live bar's next PR rises in as the last one leaves upward.
  static var liveTurn: AnyTransition {
    .asymmetric(
      insertion: .move(edge: .bottom).combined(with: .opacity),
      removal: .move(edge: .top).combined(with: .opacity))
  }

  static var islandContent: AnyTransition {
    .asymmetric(
      insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
        .animation(.smooth(duration: 0.16).delay(0.03)),
      removal: .opacity.animation(.easeOut(duration: 0.08)))
  }
}

extension PRGroup {
  var glyph: Glyph {
    switch self {
    case .open: .pullRequest
    case .merging: .mergeQueue
    case .draft: .draft
    case .merged: .merge
    }
  }

  var color: Color {
    switch self {
    case .open: Palette.open
    case .merging: Palette.merging
    case .draft: Palette.draft
    case .merged: Palette.merged
    }
  }
}

extension PullRequest {
  /// The checks that decide what happens next: the merge queue's while in it, else the PR's.
  var liveChecks: CheckSummary? {
    queuePosition == nil ? checkSummary : queueChecks ?? checkSummary
  }

  var glyph: Glyph {
    switch group {
    case .merged: .merge
    case .draft: .draft
    case .merging: .mergeQueue
    case .open: .pullRequest
    case nil: .closed
    }
  }

  /// The PR's state and the specific status when it calls for attention.
  var stateLabel: (text: String, color: Color) {
    switch group {
    case .open where status.needsAttention: (status.label, status.color)
    case .merging: ("Merging", Palette.merging)
    case .open where isWaitingToMerge: ("Auto-merge on", Palette.merging)
    case .open:
      [.checking, .unknown].contains(status)
        ? ("Open", Palette.open) : (status.label, Palette.open)
    case .draft: ("Draft", Palette.draft)
    case .merged: ("Merged", Palette.merged)
    case nil: ("Closed", Palette.failed)
    }
  }

  var glyphColor: Color {
    switch group {
    case .merged: Palette.merged
    case .draft: Palette.draft
    case .merging: Palette.merging
    case .open: Palette.open
    case nil: Palette.failed
    }
  }
}

extension PRStatus {
  var color: Color {
    switch self {
    case .failed, .mergeFailed, .conflicts, .changesRequested, .closed: Palette.failed
    case .review, .waiting, .behind, .blocked: Palette.attention
    case .ready, .opened, .readyForReview: Palette.open
    case .draft: Palette.draft
    case .merged: Palette.merged
    case .queued: Palette.merging
    case .previewReady: Palette.update
    default: .secondary
    }
  }

  /// Event glyph for banners.
  var eventGlyph: Glyph {
    switch self {
    case .merged: .merge
    case .failed, .mergeFailed: .failFill
    case .review: .eye
    case .ready: .checkFill
    case .queued: .mergeQueue
    case .draft: .draft
    case .previewReady: .globe
    default: .pullRequest
    }
  }

  var eventTitle: String {
    switch self {
    case .merged: "Merged"
    case .failed: "Checks failed"
    case .review: "Review requested"
    case .ready: "Ready to merge"
    case .queued: "Merging"
    case .draft: "New draft PR"
    default: label
    }
  }

  /// Lower shows first when several changes arrive together.
  var bannerPriority: Int {
    switch self {
    case .merged: 0
    case .failed, .mergeFailed: 1
    case .review: 2
    case .ready: 3
    case .previewReady: 4
    case .queued: 5
    case .readyForReview: 6
    case .opened, .draft: 7
    default: 8
    }
  }
}

enum Format {
  /// A short duration such as "48s", "5m 1s", or "1h 12m".
  static func duration(_ seconds: TimeInterval) -> String {
    let total = Int(max(0, seconds).rounded())
    switch total {
    case ..<60: return "\(total)s"
    case ..<3600: return total % 60 == 0 ? "\(total / 60)m" : "\(total / 60)m \(total % 60)s"
    default:
      let minutes = (total % 3600) / 60
      return minutes == 0 ? "\(total / 3600)h" : "\(total / 3600)h \(minutes)m"
    }
  }

  /// A short age such as "now", "4m", "2h", or "3d".
  static func age(_ date: Date, now: Date = Date()) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<60: return "now"
    case ..<3600: return "\(Int(seconds / 60))m"
    case ..<86_400: return "\(Int(seconds / 3600))h"
    default: return "\(Int(seconds / 86_400))d"
    }
  }
}

/// A compact segmented control whose selection slides between options.
struct PillPicker<Value: Hashable>: View {
  let options: [(value: Value, label: String)]
  @Binding var selection: Value
  var fontSize: CGFloat = 12
  @Namespace private var namespace

  var body: some View {
    HStack(spacing: 0) {
      ForEach(options, id: \.value) { option in
        let selected = option.value == selection
        Button {
          withAnimation(Motion.snappy) { selection = option.value }
        } label: {
          Text(option.label)
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(selected ? .white : .white.opacity(0.5))
            .padding(.horizontal, 10).padding(.vertical, 4.5)
            .background {
              if selected {
                Capsule().fill(.white.opacity(0.14))
                  .matchedGeometryEffect(id: "selection", in: namespace)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(2)
    .background(Capsule().fill(.white.opacity(0.06)))
  }
}

/// Check progress as a segmented ring: passed, failed, then pending.
struct CheckRing: View {
  let summary: CheckSummary
  var size: CGFloat = 13
  var lineWidth: CGFloat = 2

  var body: some View {
    let total = max(1, Double(summary.total))
    let passed = Double(summary.passed) / total
    let failed = Double(summary.failed) / total
    ZStack {
      Circle().stroke(.white.opacity(0.12), lineWidth: lineWidth)
      Circle().trim(from: 0, to: passed)
        .stroke(Palette.open, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
      Circle().trim(from: passed, to: passed + failed)
        .stroke(Palette.failed, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
      Circle().trim(from: passed + failed, to: 1)
        .stroke(Palette.merging, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
    }
    .rotationEffect(.degrees(-90))
    .frame(width: size, height: size)
  }
}

/// CI state for a PR row, as GitHub shows it: a check, a cross, or progress.
struct CheckBadge: View {
  let pr: PullRequest

  var body: some View {
    if let summary = pr.liveChecks {
      HStack(spacing: 5) {
        if summary.failed > 0 {
          Text("\(summary.failed) failed").foregroundStyle(Palette.failed)
        } else if summary.pending > 0 {
          Text("\(summary.passed)/\(summary.total)").foregroundStyle(.secondary)
        }
        if summary.failed == 0 && summary.pending == 0 {
          GlyphView(glyph: .checkFill, size: CheckIcon.size).foregroundStyle(Palette.open)
        } else {
          // In a frame as wide as the tick's, so both sit on the same centre.
          CheckRing(summary: summary).frame(width: CheckIcon.size, height: CheckIcon.size)
        }
      }
      .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
      .anchorPreference(key: CheckBadgeBounds.self, value: .bounds) { $0 }
    } else if let checks = pr.checks {
      switch checks {
      case "SUCCESS":
        GlyphView(glyph: .checkFill, size: CheckIcon.size).foregroundStyle(Palette.open)
      case "FAILURE", "ERROR":
        GlyphView(glyph: .failFill, size: CheckIcon.size).foregroundStyle(Palette.failed)
      default: Circle().fill(Palette.merging).frame(width: 7, height: 7).frame(width: 13)
      }
    }
  }
}

/// Opens a PR's preview deploy: a click for one, a dropdown to pick for several. A preview
/// still building shows dimmed.
struct PreviewChip: View {
  let pr: PullRequest
  @State private var hovered = false

  var body: some View {
    let ready = pr.readyPreviews
    if ready.count == 1, let preview = ready.first, let url = preview.url {
      Button {
        NSWorkspace.shared.open(url)
      } label: {
        globe(Palette.update)
      }
      .buttonStyle(.plain)
      .smoothHover($hovered)
      .hint("Open preview")
      .accessibilityLabel("Open the \(preview.name) preview")
    } else if ready.count > 1 {
      DropdownButton(id: "previews-\(pr.id)", trailing: true, opensOnHover: true) {
        [
          Dropdown.Section(
            id: "previews", title: nil,
            items: ready.compactMap { preview in
              preview.url.map { url in
                Dropdown.Item(id: preview.name, title: preview.name, glyph: .globe) {
                  NSWorkspace.shared.open(url)
                }
              }
            })
        ]
      } label: {
        WhenOpen { open in globe(Palette.update, count: ready.count, lit: open) }
      }
      .fixedSize()
      .smoothHover($hovered)
      .hint("Open preview")
      .accessibilityLabel("Open a preview")
    } else if pr.previews?.contains(where: { $0.state == .building }) == true {
      globe(Palette.merging).hint("Preview deploying")
    } else if pr.previews?.contains(where: { $0.state == .failed }) == true {
      globe(Palette.failed).hint("Preview failed")
    }
  }

  /// A globe in the preview's colour: blue ready, amber building, red failed; with a count
  /// when several projects deployed.
  private func globe(_ color: Color, count: Int? = nil, lit: Bool = false) -> some View {
    HStack(spacing: 3) {
      // The checks ring's size, so the two controls side by side match.
      GlyphView(glyph: .globe, size: 13)
        .foregroundStyle(color.opacity(hovered || lit ? 1 : 0.85))
      if let count {
        // Grey and the same type as the checks' count beside it.
        Text("\(count)").font(.system(size: 11.5, weight: .medium)).monospacedDigit()
          .foregroundStyle(.secondary)
      }
    }
    .contentShape(Rectangle())
  }
}

/// A repository's image: its owner's GitHub avatar, or the repository glyph until
/// that loads. Images are kept in memory so re-rendering never fetches them again.
struct RepoAvatar: View {
  let url: URL?
  var size: CGFloat = 18
  /// People are shown in circles; repositories and organizations in rounded squares.
  var circular = false
  var placeholder: Glyph = .repo
  /// A person's name, whose first letter stands in until their picture loads.
  var name: String?
  @State private var image: NSImage?

  @MainActor private static var cache: [URL: NSImage] = [:]

  var body: some View {
    Group {
      if let image = image ?? url.flatMap({ Self.cache[$0] }) {
        Image(nsImage: image).resizable().interpolation(.high)
          .frame(width: size, height: size)
          .clipShape(
            RoundedRectangle(cornerRadius: circular ? size / 2 : size * 0.28, style: .continuous))
      } else if let initial = name?.first {
        Text(String(initial).uppercased())
          .font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
          .frame(width: size, height: size)
          .background(Circle().fill(.white.opacity(0.16)))
      } else {
        GlyphView(glyph: placeholder, size: size * 0.8).foregroundStyle(.white.opacity(0.5))
          .frame(width: size, height: size)
      }
    }
    .task(id: url) {
      guard let url, Self.cache[url] == nil,
        let (data, _) = try? await URLSession.shared.data(from: url),
        let loaded = NSImage(data: data)
      else { return }
      Self.cache[url] = loaded
      withAnimation(.easeOut(duration: 0.15)) { image = loaded }
    }
  }
}

/// Fits short content to the island, or lets long content scroll in an already full island.
struct MeasuredColumn<Content: View>: View {
  var fixedHeight: CGFloat? = nil
  @ViewBuilder let content: Content
  let onHeight: (CGFloat) -> Void

  var body: some View {
    IslandScroll {
      if fixedHeight != nil {
        content
      } else {
        content.onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          onHeight($0)
        }
      }
    }
    .frame(height: fixedHeight, alignment: .top)
    .onChange(of: fixedHeight, initial: true) { _, height in
      if let height { onHeight(height) }
    }
  }
}

struct SectionHeader: View {
  let title: String
  var count: Int?
  var glyph: Glyph?
  var color: Color = .secondary

  var body: some View {
    HStack(spacing: 6) {
      if let glyph { GlyphView(glyph: glyph, size: 12).foregroundStyle(color) }
      Text(title.uppercased())
        .font(.system(size: 11, weight: .semibold)).tracking(0.6)
        .foregroundStyle(.white.opacity(0.45))
      if let count {
        Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
          .foregroundStyle(.white.opacity(0.3))
          .contentTransition(.numericText(value: Double(count)))
      }
      Spacer(minLength: 0)
    }
    .padding(.top, 14).padding(.bottom, 4).padding(.horizontal, 8)
  }
}

/// A control's name, such as "Copy branch", shown after the pointer rests on it, as a tooltip
/// would be. The
/// system's tooltips (`.help`) don't show in the island's panel, so the island draws its own.
struct HintModifier: ViewModifier {
  let text: String
  @Environment(IslandStore.self) private var store: IslandStore?
  @Environment(\.inDropdown) private var inDropdown
  /// Where the control is, kept outside SwiftUI's state: it moves on every frame of a scroll,
  /// and redrawing each control with a hint on each of those frames makes scrolling stutter.
  @State private var place = Place()
  @State private var hovering = false

  final class Place {
    var frame: CGRect = .zero
  }

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named(ChecksPreview.space))
      } action: { [place] in
        place.frame = $0
      }
      .onHover { inside in
        hovering = inside
        if !inside { store?.hideHint(text) }
      }
      .task(id: hovering) {
        guard hovering else { return }
        do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
        guard hovering, !text.isEmpty, place.frame != .zero else { return }
        store?.showHint(text, at: place.frame, inDropdown: inDropdown)
      }
      // A click acts, so the hint has done its job.
      .simultaneousGesture(TapGesture().onEnded { store?.hideHint(text) })
      .onDisappear { store?.hideHint(text) }
      .accessibilityHint(text)
  }
}

extension View {
  /// Hover text for a control, drawn by the island; none when it's empty.
  func hint(_ text: String) -> some View { modifier(HintModifier(text: text)) }
}

/// Draws the current hint under its control, or over it at the island's bottom edge, kept
/// inside the island. It never takes a click.
struct HintLayer: View {
  let store: IslandStore

  var body: some View {
    GeometryReader { proxy in
      if let hint = store.hint {
        let size = proxy.size
        ZStack(alignment: .topLeading) {
          Color.clear
          // A label, not a paragraph: one short line, as macOS tooltips are.
          Text(hint.text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(
              RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.popover)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline)
            )
            .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
            .alignmentGuide(.leading) { d in
              let x = hint.anchor.midX - d.width / 2
              return -min(max(x, 8), size.width - d.width - 8)
            }
            .alignmentGuide(.top) { d in
              let below = hint.anchor.maxY + 6
              let y = below + d.height > size.height - 6 ? hint.anchor.minY - 6 - d.height : below
              return -y
            }
            // Eases in from just above its place, and out the same way.
            .transition(
              .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: -3))
            )
            .id(hint)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
    }
    .animation(.easeOut(duration: 0.18), value: store.hint)
  }
}

/// The island's own buttons: system prominent buttons turn grey in a panel that isn't the
/// active window, which the island never is.
struct IslandButtonStyle: ButtonStyle {
  let prominent: Bool
  /// A colour for the button's text and a faint fill of it, as the island's tinted chips have.
  var tint: Color?
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(tint ?? (prominent ? .black : .white.opacity(0.85)))
      .padding(.horizontal, 14).padding(.vertical, 6)
      .background(
        Capsule().fill(tint?.opacity(0.18) ?? (prominent ? .white : .white.opacity(0.1)))
      )
      .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
      .contentShape(Capsule())
  }
}
