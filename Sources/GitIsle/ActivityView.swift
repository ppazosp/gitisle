import AppKit
import IslandCore
import SwiftUI

extension EnvironmentValues {
  @Entry var activityHeightLimit: CGFloat = .infinity
}

private let activityListInsets = EdgeInsets(top: 8, leading: 14, bottom: 4, trailing: 14)
private let activityPreviewLimit = 8

struct ActivityView: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  @Environment(\.activityHeightLimit) private var heightLimit

  var body: some View {
    Group {
      switch store.activityLayout {
      case .list:
        ActivityList(store: store, contentHeight: $contentHeight, heightLimit: heightLimit)
      case .board:
        BoardView(store: store, contentHeight: $contentHeight, heightLimit: heightLimit)
      }
    }
    // Lay out the new content once. The island animates to that size.
    .transaction(
      value: ActivityFilters(
        layout: store.activityLayout, states: store.stateFilter, query: store.activityQuery,
        repositories: store.repositoryFilter, window: store.activityWindow)
    ) { transaction in
      transaction.animation = nil
      transaction.disablesAnimations = true
    }
    .environment(\.openPullRequest) { pr in
      withAnimation(Motion.snappy) { store.openDetails(pr) }
    }
    // What GitHub lets you do to each open PR, for the state menus and the board.
    .onAppear { store.refreshQuickActionStates() }
    .environment(\.stackLinks, store.stackLinks)
    .environment(store)
  }
}

private struct ActivityList: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  let heightLimit: CGFloat
  @State private var showsAllPRs = false

  private enum Row: Identifiable {
    enum ID: Hashable {
      case header(String)
      case pile(String)
      case graph(String)
    }

    case header(RepoSection, collapsed: Bool, separated: Bool)
    case pile([PullRequest], bottom: PullRequest, trailingSpace: Bool)
    /// A repository's rows as a branch graph, every PR on a row of its own.
    case graph(String, [PullRequest])

    var id: ID {
      switch self {
      case .header(let section, _, _): .header(section.id)
      case .pile(_, let bottom, _): .pile(bottom.id)
      case .graph(let repository, _): .graph(repository)
      }
    }
  }

  var body: some View {
    let sections = store.repositories.enumerated().map { index, section in
      self.rows(for: section, separated: index > 0)
    }
    let rows = sections.flatMap(\.rows)
    let hasHiddenPRs = sections.contains { $0.hasHiddenPRs }
    let hasExpandedRepo = store.repositories.contains {
      !store.collapsedRepositories.contains($0.id)
    }
    // Count only the rows that are actually shown. At this lower bound the list
    // already fills the island, so it can scroll without measuring every row.
    let rowCount = rows.reduce(0) { count, row in
      switch row {
      case .header: count + 1
      case .pile(let pile, let bottom, _):
        count + (store.foldedStacks.contains(bottom.id) ? 1 : pile.count)
      case .graph(_, let pullRequests): count + pullRequests.count
      }
    }
    MeasuredColumn(fixedHeight: CGFloat(rowCount) * 36 >= heightLimit ? heightLimit : nil) {
      LazyVStack(alignment: .leading, spacing: 0) {
        notices
        if store.github != nil && store.repositories.isEmpty {
          ActivityEmptyState(store: store)
        }
        ForEach(rows) { item in
          // One view per item gives the lazy stack stable scroll positions across repositories.
          VStack(spacing: 0) { row(item) }
        }
        if hasExpandedRepo && (hasHiddenPRs || store.canLoadMorePRs()) {
          MorePRsRow(store: store, hasHiddenPRs: hasHiddenPRs) {
            withAnimation(Motion.snappy) { showsAllPRs = true }
          }
          .padding(.horizontal, 8).padding(.bottom, 4)
        }
      }
      .padding(activityListInsets)
    } onHeight: {
      contentHeight = $0
    }
    .animation(Motion.snappy, value: store.repositories)
  }

  private func rows(for section: RepoSection, separated: Bool) -> (
    rows: [Row], hasHiddenPRs: Bool
  ) {
    let collapsed = store.collapsedRepositories.contains(section.id)
    var rows: [Row] = [.header(section, collapsed: collapsed, separated: separated)]
    guard !collapsed else { return (rows, false) }
    let piles = PRStacks.piles(section.pullRequests, links: store.stackLinks)
    var shownByState: [PRGroup: Int] = [:]
    let visible =
      showsAllPRs
      ? piles
      : piles.filter { pile in
        guard let state = pile.first?.group else { return false }
        shownByState[state, default: 0] += 1
        return shownByState[state, default: 0] <= activityPreviewLimit
      }
    if store.listGraph {
      // The graph shows stacks itself, so each PR has its own row, newest first.
      let pullRequests = visible.flatMap { $0 }.sorted {
        (PRTree.time($0), $0.number) > (PRTree.time($1), $1.number)
      }
      rows.append(.graph(section.id, pullRequests))
      return (rows, visible.count < piles.count)
    }
    for (index, pile) in visible.enumerated() {
      if let bottom = pile.first {
        rows.append(
          .pile(pile, bottom: bottom, trailingSpace: index == visible.count - 1))
      }
    }
    return (rows, visible.count < piles.count)
  }

  @ViewBuilder private func row(_ item: Row) -> some View {
    switch item {
    case .header(let section, let collapsed, let separated):
      RepositoryHeader(section: section, collapsed: collapsed, separated: separated) {
        withAnimation(Motion.snappy) { store.toggleCollapsed(section.id) }
      }
    case .pile(let pile, let bottom, let trailingSpace):
      Group {
        if pile.count > 1 {
          ListStack(pile: pile, unfolded: !store.foldedStacks.contains(bottom.id)) {
            withAnimation(Motion.snappy) { store.toggleStack(bottom.id) }
          }
        } else {
          PRRow(pr: bottom)
        }
      }
      .padding(.bottom, trailingSpace ? 8 : 0)
      .transition(.opacity)
    case .graph(_, let pullRequests):
      ListGraphSection(prs: pullRequests, links: store.stackLinks)
        .padding(.bottom, 8)
        .transition(.opacity)
    }
  }

  @ViewBuilder private var notices: some View {
    if let error = store.githubError {
      Notice(text: error)
    }
  }
}

private struct ActivityFilters: Equatable {
  let layout: IslandStore.ActivityLayout
  let states: Set<PRGroup>
  let query: String
  let repositories: Set<String>
  let window: ActivityWindow
}

private struct Notice: View {
  let text: String
  var body: some View {
    Text(text).font(.system(size: 12)).foregroundStyle(Palette.attention)
      .textSelection(.enabled)
      .padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 10).fill(Palette.attention.opacity(0.1)))
      .padding(.vertical, 6)
  }
}

struct ActivityEmptyState: View {
  let store: IslandStore

  var body: some View {
    let searching = !store.activityQuery.isEmpty
    VStack(spacing: 0) {
      Group {
        if searching {
          Label("No matching PRs", systemImage: "xmark.circle")
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.58))
        } else {
          HStack(spacing: 8) {
            GlyphView(glyph: .checkFill, size: 14).foregroundStyle(Palette.open)
            Text(emptyMessage)
              .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7))
          }
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, searching ? 18 : 22)
      if store.canLoadMorePRs() {
        MorePRsRow(store: store)
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
      }
    }
  }

  private var emptyMessage: String {
    if !store.stateFilter.isEmpty { return "No PRs match these filters" }
    return store.activityWindow == .all ? "You're all caught up" : "No PRs in this date range"
  }
}

private struct MorePRsRow: View {
  let store: IslandStore
  var group: PRGroup?
  var hasHiddenPRs = false
  var reveal: (() -> Void)?
  @State private var hovered = false

  var body: some View {
    let loading = store.loadingMorePRs && !hasHiddenPRs
    VStack(spacing: 4) {
      Button {
        reveal?()
        if !hasHiddenPRs { Task { await store.loadMorePRs(in: group) } }
      } label: {
        HStack(spacing: 6) {
          Text(loading ? "Loading…" : "Load more PRs").lineLimit(1)
          if loading {
            ProgressView().controlSize(.mini)
          } else {
            GlyphView(glyph: .chevronDown, size: 10)
          }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(hovered ? 0.95 : 0.7))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hovered ? 0.06 : 0)))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .smoothHover($hovered)
      .disabled(!hasHiddenPRs && store.githubRefreshing)
      .hint("Load more PRs")
      if !hasHiddenPRs, let error = store.morePRsError {
        // Grey: it's GitHub's trouble and passes; colours are for what needs you.
        Text(error).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
          .lineLimit(2)
      }
    }
    .frame(maxWidth: .infinity)
  }
}

/// Summarizes a repository's PR states and toggles its section.
struct RepositoryHeader: View {
  let section: RepoSection
  let collapsed: Bool
  let separated: Bool
  let toggle: () -> Void
  @State private var hovered = false

  var body: some View {
    VStack(spacing: 0) {
      if separated {
        Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 8)
      }
      HStack(spacing: 9) {
        RepoAvatar(url: section.avatar)
        (Text(verbatim: "\(section.owner)/").foregroundStyle(.white.opacity(0.45))
          + Text(verbatim: section.name).foregroundStyle(.white))
          .font(.system(size: 13, weight: .semibold)).lineLimit(1)
        Spacer(minLength: 12)
        ForEach(PRGroup.boardOrder, id: \.self) { group in
          if let item = section.counts.first(where: { $0.group == group }) {
            HStack(spacing: 4) {
              GlyphView(glyph: group.glyph, size: 12)
              Text("\(item.count)").monospacedDigit()
                .contentTransition(.numericText(value: Double(item.count)))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(group.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(group.color.opacity(0.13)))
            .hint("\(item.count) \(group.label.lowercased())")
          }
        }
        GlyphView(glyph: .chevronDown, size: 13).foregroundStyle(.white.opacity(0.45))
          .rotationEffect(.degrees(collapsed ? -90 : 0))
          .padding(.leading, 2)
      }
      .padding(.horizontal, 10).padding(.vertical, 10)
      .background(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(.white.opacity(hovered ? 0.06 : 0))
      )
      .contentShape(Rectangle())
      .onTapGesture(perform: toggle)
      .smoothHover($hovered)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(
        "\(section.repository), \(section.pullRequests.count) pull requests, "
          + (collapsed ? "collapsed" : "expanded")
      )
      .accessibilityAction(named: collapsed ? "Expand" : "Collapse", toggle)
    }
  }
}

/// State filters shared by List and Board. Click to toggle, or secondary-click to isolate.
struct StateFilterBar: View {
  @Bindable var store: IslandStore

  var body: some View {
    let canIsolate =
      !store.repositoryPickerOpen && store.dropdown == nil && store.checksPreview == nil
    let enabledStates = store.enabledStates
    HStack(spacing: 6) {
      ActivitySearchField(query: $store.activitySearch, expanded: store.expanded)
      Rectangle().fill(Palette.hairline).frame(width: 1, height: 16).padding(.horizontal, 2)
      ForEach(PRGroup.boardOrder, id: \.self) { group in
        let count = store.stateCounts.first { $0.group == group }?.count ?? 0
        let selected = enabledStates.contains(group)
        let capped =
          group == .merged && store.activityWindow == .all && store.activityQuery.isEmpty
          && store.repositoryFilter.isEmpty && store.github?.mergedHistory?.nextCursor != nil
        StateChip(
          group: group, count: count, capped: capped, selected: selected,
          dimmed: !selected,
          action: { store.toggleState(group) },
          isolate: canIsolate ? { store.stateFilter = [group] } : nil)
      }
      Spacer(minLength: 4)
      if !store.stateFilter.isEmpty {
        Button {
          store.stateFilter = []
        } label: {
          Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white.opacity(0.6))
            .frame(width: 24, height: 24)
            .background(Circle().fill(.white.opacity(0.08)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hint("Clear filters")
        .accessibilityLabel("Clear filters")
        .transition(.opacity)
      }
    }
    .animation(Motion.snappy, value: store.stateFilter)
  }
}

private struct ActivitySearchField: View {
  @Binding var query: String
  let expanded: Bool
  @State private var focus = ActivitySearchFocus()
  @State private var hovered = false

  var body: some View {
    let capsule = Capsule()
    HStack(spacing: 6) {
      Button {
        focus.beginEditing()
      } label: {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 12, weight: .medium))
      }
      .buttonStyle(.plain)
      .accessibilityHidden(true)
      NativeActivitySearchInput(query: $query, focus: focus, expanded: expanded)
        .frame(height: 15)
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11))
            .frame(width: 12, height: 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear search")
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(.white.opacity(0.6))
    .padding(.horizontal, 10)
    .frame(width: 130, height: 24)
    .background(capsule.fill(.white.opacity(query.isEmpty ? hovered ? 0.1 : 0.06 : 0.14)))
    .background {
      ActivitySearchRegion()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .contentShape(capsule)
    .smoothHover($hovered)
  }
}

@MainActor private final class ActivitySearchFocus {
  weak var field: NSTextField?

  func beginEditing() {
    guard let field, let window = field.window else { return }
    window.makeKey()
    window.makeFirstResponder(field)
  }
}

final class ActivitySearchTextField: NSTextField {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    (window as? IslandPanel)?.activitySearchField = self
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if window !== newWindow {
      endSearchEditing()
      if let panel = window as? IslandPanel, panel.activitySearchField === self {
        panel.activitySearchField = nil
      }
    }
    super.viewWillMove(toWindow: newWindow)
  }

  func endSearchEditing() {
    guard let window else { return }
    if let editor = currentEditor() {
      if window.firstResponder === editor { window.makeFirstResponder(nil) }
      if currentEditor() === editor { window.endEditing(for: self) }
    }
    if window.firstResponder === self { window.makeFirstResponder(nil) }
  }
}

private struct NativeActivitySearchInput: NSViewRepresentable {
  @Binding var query: String
  let focus: ActivitySearchFocus
  let expanded: Bool

  func makeCoordinator() -> Coordinator { Coordinator(query: $query) }

  func makeNSView(context: Context) -> ActivitySearchTextField {
    let field = ActivitySearchTextField()
    let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    field.isEditable = true
    field.isSelectable = true
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.cell?.usesSingleLineMode = true
    field.font = font
    field.textColor = .white.withAlphaComponent(0.95)
    field.placeholderAttributedString = NSAttributedString(
      string: "Title, repo, #123",
      attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.6)])
    field.setAccessibilityLabel("Search pull requests")
    field.setAccessibilityHelp("Search by pull request title, repository, or number")
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.delegate = context.coordinator
    focus.field = field
    return field
  }

  func updateNSView(_ field: ActivitySearchTextField, context: Context) {
    context.coordinator.query = $query
    if let editor = field.currentEditor() {
      if editor.string != query { editor.string = query }
    } else if field.stringValue != query {
      field.stringValue = query
    }
    if !expanded { field.endSearchEditing() }
  }

  static func dismantleNSView(_ field: ActivitySearchTextField, coordinator: Coordinator) {
    field.endSearchEditing()
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var query: Binding<String>

    init(query: Binding<String>) {
      self.query = query
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      query.wrappedValue = field.stringValue
    }
  }
}

/// Give the panel the whole capsule's bounds, including the search and clear buttons.
private struct ActivitySearchRegion: NSViewRepresentable {
  func makeNSView(context: Context) -> ClickArea { ClickArea() }
  func updateNSView(_ view: ClickArea, context: Context) {}

  final class ClickArea: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      (window as? IslandPanel)?.activitySearchRegion = self
    }
  }
}

private struct StateChip: View {
  let group: PRGroup
  let count: Int
  var capped = false
  let selected: Bool
  let dimmed: Bool
  let action: () -> Void
  let isolate: (() -> Void)?
  @State private var hovered = false

  var body: some View {
    let capsule = Capsule(style: .circular)
    Button(action: action) {
      HStack(spacing: 5) {
        GlyphView(glyph: group.glyph, size: 12)
        Text(group.label).lineLimit(1).fixedSize()
        Text(capped ? "\(count)+" : "\(count)").monospacedDigit().opacity(0.7)
          .lineLimit(1).fixedSize()
          .contentTransition(.numericText(value: Double(count)))
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(group.color)
      .padding(.horizontal, 10).padding(.vertical, 5)
      // Selection is a fill, like the date and layout controls beside it: tinted when
      // selected, none when not, and a faint tint on hover.
      .background(
        capsule.fill(group.color.opacity(selected ? (hovered ? 0.26 : 0.2) : (hovered ? 0.1 : 0)))
      )
      .opacity(dimmed && !hovered ? 0.5 : 1)
      .contentShape(capsule)
    }
    .buttonStyle(.plain)
    .overlay {
      if let isolate {
        StateChipSecondaryClick(action: isolate)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .smoothHover($hovered)
    .hint(helpText)
    .accessibilityLabel("\(group.label), \(count)")
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityActions {
      if let isolate {
        Button("Show only \(group.label)", action: isolate)
      }
    }
  }

  private var helpText: String {
    selected ? "Hide \(group.label.lowercased())" : "Show \(group.label.lowercased())"
  }
}

/// Handles a secondary click before the island's context menu sees it.
private struct StateChipSecondaryClick: NSViewRepresentable {
  let action: () -> Void

  func makeNSView(context: Context) -> ClickArea { ClickArea() }

  func updateNSView(_ view: ClickArea, context: Context) { view.action = action }

  static func dismantleNSView(_ view: ClickArea, coordinator: ()) { view.stopMonitoring() }

  final class ClickArea: NSView {
    var action: (() -> Void)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stopMonitoring()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) {
        [weak self] event in
        guard let self, let window, event.window === window, let action,
          event.type == .rightMouseDown || event.modifierFlags.contains(.control)
        else { return event }
        let point = convert(event.locationInWindow, from: nil)
        let radius = bounds.height / 2
        guard visibleRect.contains(point),
          NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).contains(point)
        else { return event }
        (window as? IslandPanel)?.activitySearchField?.endSearchEditing()
        action()
        return nil
      }
    }

    func stopMonitoring() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}

/// A PR's right-click menu: open or copy it, then the changes GitHub lets you make to it, as
/// its state menu offers them, and its share card last. A merge can't be undone, so it opens
/// the PR's page, where it takes a press and hold; an admin's merge past the merge queue stays
/// on the page alone.
struct PRContextMenu: View {
  let pr: PullRequest
  @Environment(IslandStore.self) private var store: IslandStore?

  var body: some View {
    Button("Open on GitHub") { NSWorkspace.shared.open(pr.url) }
    Button("Copy link") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(pr.url.absoluteString, forType: .string)
    }
    if let store {
      if let state = store.quickActionState(of: pr), case let actions = PRAction.quick(state),
        !actions.isEmpty
      {
        Divider()
        ForEach(actions, id: \.self) { action in
          let title = action.label(state: state)
          Button(action.needsConfirmation ? "\(title)…" : title) {
            if action.needsConfirmation {
              store.confirmMerge(pr)
            } else {
              store.perform(action, on: pr, fromPage: false)
            }
          }
          .disabled(store.isChanging(pr.id))
        }
      }
      Divider()
      ShareCardActions(store: store, pr: pr)
    }
  }
}

/// "on #4340" for a PR built on another, or a restack hint once that one merged.
private struct StackLabel: View {
  let link: PRStacks.Link?

  var body: some View {
    if let parent = link?.parent {
      Text(verbatim: "on #\(parent.number)")
    } else if let merged = link?.mergedParent {
      Text("restack: #\(merged.number) merged").foregroundStyle(Palette.attention)
    }
  }
}

/// The elbow joining a stacked PR to the one it sits on, one step in per level.
private struct StackConnector: View {
  let depth: Int

  var body: some View {
    GeometryReader { geometry in
      let x = geometry.size.width - 8
      Path { path in
        path.move(to: CGPoint(x: x, y: -10))
        path.addLine(to: CGPoint(x: x, y: geometry.size.height / 2 - 3))
        path.addQuadCurve(
          to: CGPoint(x: x + 5, y: geometry.size.height / 2),
          control: CGPoint(x: x, y: geometry.size.height / 2))
        path.addLine(to: CGPoint(x: geometry.size.width + 4, y: geometry.size.height / 2))
      }
      .stroke(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }
    .frame(width: CGFloat(depth) * 14)
  }
}

/// A list row's face: the PR's mark, title, number, state and age, with what goes at its
/// right. The list's rows and the share card both draw it.
struct PRRowFace<Trailing: View>: View {
  let pr: PullRequest
  var pile: [PullRequest]?
  var numberLink = false
  var stackLink: PRStacks.Link?
  var hovered = false
  /// In the list: the state icon sits in a circle of its own, which lights up in the state's
  /// colour when it opens the PR's state menu (`menu`).
  var badge = false
  var menu = false
  /// The pointer is on the icon, or its menu is open.
  var badgeHighlighted = false
  /// GitHub is making a change to the PR's state.
  var busy = false
  /// Room on the left for the list's branch graph, which draws its own stacks.
  var graphInset: CGFloat = 0
  @ViewBuilder let trailing: Trailing

  /// The icon's circle, the same on every list row so titles line up. As wide as the row's
  /// side padding is from it, so its highlight sits the same distance from the row's top,
  /// bottom and side.
  static var badgeWidth: CGFloat { 30 }

  var body: some View {
    HStack(spacing: 10) {
      if graphInset > 0 {
        Color.clear.frame(width: graphInset - 10)
      } else if pile == nil, let depth = stackLink?.depth, depth > 0 {
        StackConnector(depth: min(depth, 3))
      }
      if let pile {
        StackIcon(pile: pile).frame(width: badge ? Self.badgeWidth : 18)
      } else if badge {
        Group {
          if busy {
            ProgressView().controlSize(.small).scaleEffect(0.8)
          } else {
            GlyphView(glyph: pr.glyph, size: 15).foregroundStyle(pr.glyphColor)
          }
        }
        .frame(width: Self.badgeWidth, height: Self.badgeWidth)
        .background(Circle().fill(pr.glyphColor.opacity(badgeHighlighted ? 0.22 : 0)))
        .anchorPreference(key: PRIconBounds.self, value: .bounds) { $0 }
      } else {
        GlyphView(glyph: pr.glyph, size: 15).foregroundStyle(pr.glyphColor)
          .frame(width: 18)
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(pr.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          PRNumber(number: pr.number, link: numberLink)
          if pile == nil { StackLabel(link: stackLink) }
          Text("·")
          Text(pr.stateLabel.text).foregroundStyle(pr.stateLabel.color)
          Text("·")
          Text(Format.age(pr.mergedAt ?? pr.updatedAt))
        }
        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
      }
      Spacer(minLength: 8)
      trailing
    }
    .padding(.vertical, 7).padding(.horizontal, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(.white.opacity(hovered ? 0.07 : 0))
    )
  }
}

struct PRRow: View {
  let pr: PullRequest
  /// On a folded stack: the PRs it holds, counted in place of "on #436".
  var pile: [PullRequest]?
  /// Room on the left for the list's branch graph.
  var graphInset: CGFloat = 0
  /// What a click does instead of opening the PR, such as unfolding its stack.
  var tap: (() -> Void)?
  @State private var hovered = false
  /// The pointer is on the PR's number, its link to GitHub.
  @State private var numberHovered = false
  /// The pointer is on the state icon, which opens the PR's state menu.
  @State private var iconHovered = false
  @Environment(\.openPullRequest) private var open
  @Environment(\.stackLinks) private var stacks
  @Environment(IslandStore.self) private var store

  var body: some View {
    let hasMenu = pile == nil && pr.state == "OPEN"
    Button {
      // ⌘-click opens GitHub, as a link would.
      if NSEvent.modifierFlags.contains(.command) {
        NSWorkspace.shared.open(pr.url)
      } else if let tap {
        tap()
      } else {
        open(pr)
      }
    } label: {
      PRRowFace(
        pr: pr, pile: pile, numberLink: numberHovered, stackLink: stacks[pr.id], hovered: hovered,
        badge: true, menu: hasMenu,
        badgeHighlighted: hasMenu
          && (iconHovered || store.dropdown?.id == PRStateIconMenu.dropdownID(pr)),
        busy: store.isChanging(pr.id), graphInset: graphInset
      ) {
        if let position = pr.queuePosition, pr.state == "OPEN" {
          Text(verbatim: "#\(position) in queue").font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.merging)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Palette.merging.opacity(0.14)))
        }
        if pr.state == "OPEN" { PreviewChip(pr: pr) }
        if pr.state == "OPEN" { CheckBadge(pr: pr) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle())
    .overlayPreferenceValue(PRNumberBounds.self) {
      PRNumberLink(url: pr.url, bounds: $0, hovered: $numberHovered)
    }
    .overlayPreferenceValue(PRIconBounds.self) { bounds in
      if hasMenu { PRStateIconMenu(pr: pr, bounds: bounds, hovered: $iconHovered) }
    }
    .smoothHover($hovered)
    .onAppear {
      if store.previewHover == pr.id {
        hovered = true
        numberHovered = true
      }
    }
    // On the row, not its icon: a hint inside the row's label takes the click on it.
    .hint(pile == nil ? "Open PR" : "Open stack")
    .contextMenu { PRContextMenu(pr: pr) }
    .accessibilityLabel("\(pr.title), \(pr.repository) number \(pr.number), \(pr.stateLabel.text)")
    .prChecksControl(pr)
  }
}

/// A PR's number after the GitHub mark, as a link to the PR on GitHub, the same mark that
/// opens it from its page. Both brighten with the pointer on them.
struct PRNumber: View {
  let number: Int
  let link: Bool

  var body: some View {
    HStack(spacing: 4) {
      GlyphView(glyph: .github, size: 11.5)
      Text(verbatim: "#\(number)").monospacedDigit()
    }
    .foregroundStyle(.white.opacity(link ? 0.9 : 0.45))
    .anchorPreference(key: PRNumberBounds.self, value: .bounds) { $0 }
  }
}

/// Where a row's or card's number is, so its link can sit over it.
struct PRNumberBounds: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

/// Where a row's state icon is, so its menu can sit over it.
struct PRIconBounds: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

/// An open PR's state icon in the list, as a control: it opens the menu the PR's number badge
/// opens on its page, without the admin's merge past the merge queue, which stays there. It
/// sits over the icon, above the row's own button, as the number's link does.
private struct PRStateIconMenu: View {
  let pr: PullRequest
  let bounds: Anchor<CGRect>?
  @Binding var hovered: Bool
  @Environment(IslandStore.self) private var store

  static func dropdownID(_ pr: PullRequest) -> String { "row-state-\(pr.id)" }

  var body: some View {
    let state = store.quickActionState(of: pr)
    GeometryReader { proxy in
      if let bounds {
        let rect = proxy[bounds]
        DropdownButton(id: Self.dropdownID(pr)) {
          sections(state)
        } label: {
          Color.clear.contentShape(Rectangle()).frame(width: rect.width, height: rect.height)
        }
        .disabled(store.isChanging(pr.id))
        .onHover { inside in
          withAnimation(.easeOut(duration: 0.1)) { hovered = inside }
          if inside { store.refreshQuickActionStates() }
        }
        .hint("Change state")
        .accessibilityLabel("Change the state of number \(pr.number)")
        // Placed, not offset: the dropdown opens from the control's laid-out frame.
        .position(x: rect.midX, y: rect.midY)
      }
    }
    // Read once the menu opened before GitHub answered: its rows fill in.
    .onChange(of: state) {
      guard store.dropdown?.id == Self.dropdownID(pr) else { return }
      store.dropdown?.sections = sections(state)
    }
  }

  private func sections(_ state: PRActionState?) -> [Dropdown.Section] {
    guard let state else {
      store.refreshQuickActionStates()
      return [note("Reading from GitHub…")]
    }
    let actions = PRAction.quick(state)
    guard !actions.isEmpty else {
      return [note(PRStateMenu.stateName(state), hint: "GitHub doesn't let you change it now")]
    }
    return PRStateMenu.sections(actions, state: state) {
      store.perform($0, on: pr, fromPage: false)
    }
  }

  private func note(_ title: String, hint: String? = nil) -> Dropdown.Section {
    Dropdown.Section(
      id: "note", title: nil,
      items: [Dropdown.Item(id: "note", title: title, enabled: false, hint: hint) {}])
  }
}

/// Opens a PR on GitHub from its number. It sits over the number, above the row's own
/// button: a button inside another button's label doesn't get its clicks.
private struct PRNumberLink: View {
  let url: URL
  let bounds: Anchor<CGRect>?
  @Binding var hovered: Bool

  var body: some View {
    GeometryReader { proxy in
      if let bounds {
        let rect = proxy[bounds].insetBy(dx: -3, dy: -3)
        Color.clear
          .contentShape(Rectangle())
          .frame(width: rect.width, height: rect.height)
          // Placed, not offset: an offset moves what's drawn, but the pointer's hover area
          // stays at the row's corner, which lit the link up left of the title.
          .position(x: rect.midX, y: rect.midY)
          .onTapGesture { NSWorkspace.shared.open(url) }
          .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovered = inside }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
          }
          .hint("Open on GitHub")
          .accessibilityElement()
          .accessibilityLabel("Open on GitHub")
          .accessibilityAddTraits(.isLink)
      }
    }
  }
}

/// PRs as a board: one column per state, each scrolling on its own.
private struct BoardView: View {
  let store: IslandStore
  @Binding var contentHeight: CGFloat
  let heightLimit: CGFloat
  @State private var heights: [PRGroup: CGFloat] = [:]
  @State private var expanded: Set<PRGroup> = []
  /// The column a dragged card is over, when it isn't the card's own.
  @State private var dropTarget: PRGroup?
  /// The card being dragged: the card itself follows the pointer, over the columns, and its
  /// place in its column stays empty until it lands.
  @State private var drag: BoardDrag?
  @State private var columnFrames: [PRGroup: CGRect] = [:]

  static let space = "board"

  var body: some View {
    // Every state the filters show keeps its column, even with no PRs in it.
    HStack(alignment: .top, spacing: 10) {
      ForEach(store.sections) { section in
        let piles = PRStacks.piles(section.pullRequests, links: store.stackLinks)
        let visible = piles.prefix(
          expanded.contains(section.group) ? piles.count : activityPreviewLimit)
        // Even one card from each of these piles fills a tall column.
        let fixedHeight = CGFloat(visible.count) * 60 >= heightLimit ? heightLimit : nil
        MeasuredColumn(fixedHeight: fixedHeight) {
          column(
            section, piles: visible, hidden: piles.count - visible.count,
            emptyHeight: emptyHeight
          )
          .padding(.top, 10).padding(.bottom, 4)
        } onHeight: { height in
          var next = heights
          next[section.group] = height
          heights = next
          report(next)
        }
        .frame(maxWidth: .infinity)
        .background(dropHighlight(section.group))
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .named(Self.space))
        } action: {
          columnFrames[section.group] = $0
        }
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 16)
    .overlay(alignment: .topLeading) { draggedCard }
    .coordinateSpace(name: Self.space)
    .environment(
      \.boardDragging,
      BoardDragging(draggedID: drag?.pr.id, changed: dragChanged, ended: dragEnded)
    )
    .animation(Motion.snappy, value: store.sections)
    .onChange(of: store.sections.map(\.group)) { report(heights) }
  }

  /// The dragged card, over everything on the board, a little lifted.
  @ViewBuilder private var draggedCard: some View {
    if let drag {
      let lifted = drag.translation != .zero
      PRCardFace(pr: drag.pr, stackLink: store.stackLinks[drag.pr.id], hovered: true) {
        if drag.landing {
          ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 14)
        }
        if drag.pr.state == "OPEN" { CheckBadge(pr: drag.pr) }
      }
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.popover))
      .frame(width: drag.origin.width, height: drag.origin.height)
      .scaleEffect(lifted ? 1.03 : 1)
      .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 14, y: 8)
      .offset(
        x: drag.origin.minX + drag.translation.width,
        y: drag.origin.minY + drag.translation.height
      )
      .allowsHitTesting(false)
    }
  }

  private func dragChanged(_ pr: PullRequest, from frame: CGRect, _ value: DragGesture.Value) {
    if drag == nil {
      // What GitHub allows is read as the card lifts, so the drop can act at once.
      store.refreshQuickActionStates()
      store.dropdown = nil
    }
    drag = BoardDrag(pr: pr, origin: drag?.origin ?? frame, translation: value.translation)
    let over = column(at: value.location)
    let target = over == pr.boardGroup ? nil : over
    if target != dropTarget {
      withAnimation(.easeOut(duration: 0.12)) { dropTarget = target }
    }
  }

  /// A drop on another column makes the change that leads there, and the card lands in it at
  /// once. While GitHub is asked what it allows, the card waits where it was dropped. Anywhere
  /// else, or when GitHub doesn't allow it, the card goes back to its place.
  private func dragEnded(_ value: DragGesture.Value) {
    guard let current = drag else { return }
    withAnimation(.easeOut(duration: 0.12)) { dropTarget = nil }
    guard let target = column(at: value.location), target != current.pr.boardGroup else {
      return slideBack(current)
    }
    drag?.landing = true
    Task {
      let outcome = await store.move(current.pr, to: target)
      guard drag?.pr.id == current.pr.id else { return }
      if outcome == .moved {
        drag = nil
      } else {
        slideBack(current)
      }
    }
  }

  private func slideBack(_ current: BoardDrag) {
    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
      drag?.translation = .zero
      drag?.landing = false
    } completion: {
      if drag?.pr.id == current.pr.id, drag?.translation == .zero { drag = nil }
    }
  }

  /// The column under the pointer: the nearest one across, once the pointer is below the
  /// columns' tops.
  private func column(at point: CGPoint) -> PRGroup? {
    let shown = store.sections.compactMap { section in
      columnFrames[section.group].map { (group: section.group, frame: $0) }
    }
    guard let top = shown.map(\.frame.minY).min(), point.y >= top - 20 else { return nil }
    return shown.min { abs($0.frame.midX - point.x) < abs($1.frame.midX - point.x) }?.group
  }

  private func dropHighlight(_ group: PRGroup) -> some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous)
      .fill(group.color.opacity(0.08))
      .strokeBorder(group.color.opacity(0.45), lineWidth: 1)
      .padding(.horizontal, -4)
      .opacity(dropTarget == group ? 1 : 0)
  }

  /// An empty column's placeholder sits in the middle of the board as tall as it shows: the
  /// tallest column with PRs, up to the island's limit, past which columns scroll. Only
  /// columns with PRs count, so the placeholder never sizes itself.
  private var emptyHeight: CGFloat {
    let filled = Set(store.sections.filter { !$0.pullRequests.isEmpty }.map(\.group))
    let tallest = heights.filter { filled.contains($0.key) }.values.max() ?? 0
    // The header, its spacing, and the column's padding sit above and below the placeholder.
    return max(110, min(tallest, heightLimit) - 46)
  }

  /// The tallest visible column sets the island height. Before GitHub answers there are no
  /// columns, so this must not overwrite the height with zero.
  private func report(_ heights: [PRGroup: CGFloat]) {
    let visible = Set(store.sections.map(\.group))
    guard let tallest = heights.filter({ visible.contains($0.key) }).values.max() else { return }
    contentHeight = tallest
  }

  private func column(
    _ section: PRSection, piles: ArraySlice<[PullRequest]>, hidden: Int, emptyHeight: CGFloat
  ) -> some View {
    LazyVStack(alignment: .leading, spacing: 8) {
      BoardColumnHeader(section: section)
        .padding(.horizontal, 4).padding(.top, 4)
      if piles.isEmpty {
        EmptyBoardColumn(group: section.group).frame(height: emptyHeight)
          .transition(.opacity)
      }
      ForEach(piles, id: \.first?.id) { pile in
        if pile.count > 1, let bottom = pile.first {
          StackPile(pile: pile, fanned: !store.foldedStacks.contains(bottom.id)) {
            withAnimation(Motion.snappy) { store.toggleStack(bottom.id) }
          }
          .transition(.opacity)
        } else if let pr = pile.first {
          PRCard(pr: pr).transition(.opacity)
        }
      }
      if hidden > 0 || store.canLoadMorePRs(in: section.group) {
        MorePRsRow(store: store, group: section.group, hasHiddenPRs: hidden > 0) {
          withAnimation(Motion.snappy) { _ = expanded.insert(section.group) }
        }
      }
    }
  }
}

/// Stands in for the cards of a column with no PRs: its state's icon over a quiet line,
/// centred in the height it's given.
private struct EmptyBoardColumn: View {
  let group: PRGroup

  var body: some View {
    VStack(spacing: 8) {
      GlyphView(glyph: group.glyph, size: 22)
        .foregroundStyle(group.color.opacity(0.45))
      Text("No \(group.label.lowercased()) PRs")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.3))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("No \(group.label.lowercased()) pull requests")
  }
}

private struct BoardColumnHeader: View {
  let section: PRSection

  var body: some View {
    let repositories = Dictionary(grouping: section.pullRequests, by: \.repository)
    // Busiest first, so the repositories that fit are the ones with the most PRs.
    let ordered = repositories.keys.sorted { lhs, rhs in
      let leftCount = repositories[lhs]?.count ?? 0
      let rightCount = repositories[rhs]?.count ?? 0
      return leftCount == rightCount ? lhs < rhs : leftCount > rightCount
    }
    HStack(spacing: 6) {
      HStack(spacing: 6) {
        GlyphView(glyph: section.group.glyph, size: 13).foregroundStyle(section.group.color)
        Text(section.group.label).font(.system(size: 12.5, weight: .semibold))
        Text("\(section.pullRequests.count)").font(.system(size: 12, weight: .semibold))
          .monospacedDigit().foregroundStyle(.white.opacity(0.35))
      }
      .fixedSize(horizontal: true, vertical: false)
      // As many repositories as fit, then a "+N" for the rest; nothing is ever cut off.
      // Hovering anywhere on them lists every repository in the column.
      HStack {
        Spacer(minLength: 0)
        if !ordered.isEmpty {
          DropdownButton(
            id: "repos-\(section.group.rawValue)", trailing: true, opensOnHover: true
          ) {
            [
              Dropdown.Section(
                id: "repos", title: nil,
                items: ordered.map { repo in
                  Dropdown.Item(
                    id: repo, title: repo, repository: true,
                    avatar: repositories[repo]?.lazy.compactMap(\.ownerAvatar).first,
                    detail: "\(repositories[repo]?.count ?? 0)"
                  ) {
                    if let url = URL(string: "https://github.com/\(repo)/pulls") {
                      NSWorkspace.shared.open(url)
                    }
                  }
                })
            ]
          } label: {
            WhenOpen { open in
              ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: ordered.count, through: 0, by: -1)), id: \.self) {
                  shown in
                  HStack(spacing: 4) {
                    ForEach(ordered.prefix(shown), id: \.self) { repo in
                      badge(
                        repo, count: repositories[repo]?.count ?? 0, owner: repositories[repo],
                        open: open)
                    }
                    if shown < ordered.count { more(ordered.count - shown, open: open) }
                  }
                }
              }
              .opacity(open ? 1 : 0.9)
            }
          }
          .accessibilityLabel("Repositories in \(section.group.label)")
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .frame(height: 20)
  }

  /// One repository's PRs in this column: its owner's avatar, its name and a count, in grey
  /// so the column's title keeps the colour.
  private func badge(_ repo: String, count: Int, owner pulls: [PullRequest]?, open: Bool)
    -> some View
  {
    let name = repo.split(separator: "/").last.map(String.init) ?? repo
    let label = "\(repo), \(count) \(section.group.label.lowercased()) pull requests"
    return HStack(spacing: 4) {
      RepoAvatar(url: pulls?.lazy.compactMap(\.ownerAvatar).first, size: 12)
      Text(name).foregroundStyle(.white.opacity(open ? 0.95 : 0.75)).lineLimit(1)
      Text("\(count)").monospacedDigit()
    }
    .font(.system(size: 11, weight: .semibold))
    .foregroundStyle(.white.opacity(open ? 0.8 : 0.6))
    .padding(.horizontal, 6).padding(.vertical, 4)
    // The list covers every repository, so every badge lights up with the "+N" while it's open.
    .background(Capsule().fill(.white.opacity(open ? 0.16 : 0.08)))
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }

  /// How many repositories didn't fit; the column's dropdown lists them all.
  private func more(_ hidden: Int, open: Bool) -> some View {
    Text("+\(hidden)")
      .font(.system(size: 11, weight: .semibold)).monospacedDigit()
      .foregroundStyle(.white.opacity(open ? 0.9 : 0.6))
      .padding(.horizontal, 7).padding(.vertical, 4)
      .background(Capsule().fill(.white.opacity(open ? 0.16 : 0.08)))
      .fixedSize()
  }
}

/// A board card's face: repository, number, title and state, with what goes at its bottom
/// right. The board's cards and the share card both draw it.
struct PRCardFace<Trailing: View>: View {
  let pr: PullRequest
  /// On a folded pile: the PRs it holds, counted in place of "on #436".
  var pile: [PullRequest]?
  /// The pointer is on the number, which then reads as a link.
  var numberLink = false
  var stackLink: PRStacks.Link?
  var hovered = false
  /// The owner's picture, for a renderer that can't wait for it to load.
  var avatar: NSImage?
  /// Stretches to the height it's given, the state line at the bottom, as on a share card.
  var fills = false
  @ViewBuilder let trailing: Trailing

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      // Its text shares one baseline; the picture centres on the letters.
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Group {
          if let avatar {
            Image(nsImage: avatar).resizable().interpolation(.high).frame(width: 14, height: 14)
              .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
          } else {
            RepoAvatar(url: pr.ownerAvatar, size: 14)
          }
        }
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3.8 }
        Text(verbatim: pr.repository.split(separator: "/").last.map(String.init) ?? "")
          .lineLimit(1)
        Spacer(minLength: 4)
        if let pile {
          StackCount(pile: pile)
        }
        PRNumber(number: pr.number, link: numberLink)
        if pile == nil { StackLabel(link: stackLink) }
      }
      .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
      Text(pr.title).font(.system(size: 12, weight: .medium)).lineLimit(fills ? 4 : 2)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
      if fills { Spacer(minLength: 0) }
      HStack(spacing: 6) {
        Text(pr.stateLabel.text).foregroundStyle(pr.stateLabel.color).lineLimit(1)
        Spacer(minLength: 4)
        trailing
      }
      .font(.system(size: 11.5, weight: .medium))
    }
    .padding(10)
    .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(.white.opacity(hovered ? 0.085 : 0.045))
    )
  }
}

private struct PRCard: View {
  let pr: PullRequest
  /// On a folded pile: the PRs it holds, counted in place of "on #436".
  var pile: [PullRequest]?
  /// What a click does instead of opening the PR, such as fanning out its pile.
  var tap: (() -> Void)?
  @State private var hovered = false
  /// The pointer is on the PR's number, its link to GitHub.
  @State private var numberHovered = false
  /// Where the card sits on the board, for a drag to lift it from.
  @State private var frame: CGRect = .zero
  /// A drag just ended on it, so the click that ends it doesn't open the PR.
  @State private var dragged = false
  @Environment(\.openPullRequest) private var open
  @Environment(\.stackLinks) private var stacks
  @Environment(\.boardDragging) private var dragging
  @Environment(IslandStore.self) private var store

  var body: some View {
    Button {
      guard !dragged else { return }
      if NSEvent.modifierFlags.contains(.command) {
        NSWorkspace.shared.open(pr.url)
      } else if let tap {
        tap()
      } else {
        open(pr)
      }
    } label: {
      PRCardFace(
        pr: pr, pile: pile, numberLink: numberHovered, stackLink: stacks[pr.id],
        hovered: hovered
      ) {
        if store.isChanging(pr.id) {
          // Laid out as tall as the line, so the card doesn't grow while it spins.
          ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 14)
        }
        if pr.state == "OPEN" { PreviewChip(pr: pr) }
        if pr.state == "OPEN" { CheckBadge(pr: pr) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle())
    .overlayPreferenceValue(PRNumberBounds.self) {
      PRNumberLink(url: pr.url, bounds: $0, hovered: $numberHovered)
    }
    .smoothHover($hovered)
    // Read what GitHub allows while the pointer is on the card, before it's picked up.
    .onChange(of: hovered) { if hovered, pr.state == "OPEN" { store.refreshQuickActionStates() } }
    .onAppear {
      if store.previewHover == pr.id {
        hovered = true
        numberHovered = true
      }
    }
    .hint("Open PR")
    .contextMenu { PRContextMenu(pr: pr) }
    // While dragged, the card is the one following the pointer; its place stays empty.
    .opacity(dragging?.draggedID == pr.id ? 0 : 1)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named(BoardView.space))
    } action: {
      frame = $0
    }
    .simultaneousGesture(
      DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardView.space))
        .onChanged { value in
          dragged = true
          dragging?.changed(pr, frame, value)
        }
        .onEnded { value in
          dragging?.ended(value)
          Task {
            try? await Task.sleep(for: .seconds(0.2))
            dragged = false
          }
        },
      including: pr.state == "OPEN" && dragging != nil ? .all : .subviews
    )
    .accessibilityLabel("\(pr.title), \(pr.repository) number \(pr.number), \(pr.stateLabel.text)")
    .prChecksControl(pr)
  }
}

/// A card dragged across the board: the PR, where it was picked up, and how far it has moved.
struct BoardDrag: Equatable {
  var pr: PullRequest
  var origin: CGRect
  var translation: CGSize
  /// Dropped, waiting for GitHub's word on what it allows.
  var landing = false
}

/// How a board card tells the board it's being dragged.
struct BoardDragging {
  var draggedID: String?
  var changed: (PullRequest, CGRect, DragGesture.Value) -> Void
  var ended: (DragGesture.Value) -> Void
}

extension EnvironmentValues {
  /// Only on the board, whose cards can be dragged between columns.
  @Entry var boardDragging: BoardDragging?
}

/// A stack's PRs in one board column, as a pile with its top PR in front and the cards below
/// peeking out. A click fans the cards out from under it, top PR first; a click on the count
/// above them folds them back. The cards stay the same views throughout, so they slide
/// rather than swap.
private struct StackPile: View {
  let pile: [PullRequest]
  let fanned: Bool
  let toggle: () -> Void

  var body: some View {
    let cards = Array(pile.reversed())
    VStack(alignment: .leading, spacing: fanned ? 6 : 0) {
      if fanned {
        FoldStack(pile: pile, action: toggle).transition(.opacity)
      }
      ForEach(Array(cards.enumerated()), id: \.element.id) { index, pr in
        if index == 0 {
          PRCard(pr: pr, pile: fanned ? nil : pile, tap: fanned ? nil : toggle)
            // Cards are see-through; a solid back keeps the ones below from showing through.
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black))
            .zIndex(Double(cards.count))
        } else {
          let peeking = index <= 2
          PRCard(pr: pr)
            // Folded, only the card's bottom edge shows, solid and a step narrower per card.
            .overlay {
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(white: index == 1 ? 0.07 : 0.045))
                .opacity(fanned ? 0 : 1)
            }
            .frame(height: fanned ? nil : (peeking ? 4.5 : 0), alignment: .bottom)
            .clipped()
            .padding(.horizontal, fanned ? 0 : CGFloat(index) * 5)
            .opacity(fanned || peeking ? 1 : 0)
            .allowsHitTesting(fanned)
            .zIndex(Double(cards.count - index))
        }
      }
    }
    .hint(fanned ? "" : "Show stack")
  }
}

/// A stack in the list. Folded, only its top PR shows, with the stack's count; unfolded, the
/// rows below it open above it, bottom PR first. The rows stay the same views either way, so
/// they open and close rather than swap.
private struct ListStack: View {
  let pile: [PullRequest]
  let unfolded: Bool
  let toggle: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      if unfolded {
        FoldStack(pile: pile, action: toggle).transition(.opacity)
      }
      ForEach(pile) { pr in
        let top = pr.id == pile.last?.id
        PRRow(pr: pr, pile: unfolded || !top ? nil : pile, tap: unfolded ? nil : toggle)
          .frame(height: unfolded || top ? nil : 0, alignment: .top)
          .clipped()
          .opacity(unfolded || top ? 1 : 0)
          .allowsHitTesting(unfolded || top)
      }
    }
  }
}

/// A folded stack's icon in the list: a stack coloured by its worst PR, with its count on the
/// lower corner.
private struct StackIcon: View {
  let pile: [PullRequest]

  var body: some View {
    Image(systemName: "square.stack.3d.up").font(.system(size: 14, weight: .medium))
      .foregroundStyle(StackCount.color(pile))
      // On the stack's lower corner in grey, outlined in black so it reads over any colour.
      .overlay(alignment: .bottomTrailing) {
        Text("\(pile.count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
          .foregroundStyle(Color(white: 0.6))
          .shadow(color: .black, radius: 0, x: 1, y: 0).shadow(
            color: .black, radius: 0, x: -1, y: 0
          )
          .shadow(color: .black, radius: 0, x: 0, y: 1).shadow(
            color: .black, radius: 0, x: 0, y: -1
          )
          .fixedSize()
          .offset(x: 2, y: 3)
      }
  }
}

/// Above an unfolded stack: its count and a chevron that folds it again.
private struct FoldStack: View {
  let pile: [PullRequest]
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        StackCount(pile: pile)
        Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
          .foregroundStyle(.white.opacity(0.4))
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8).padding(.vertical, 3).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hint("Fold the stack")
  }
}

/// The stack icon and how many PRs the stack holds, coloured by its worst PR, so a folded
/// pile can't hide a failure.
private struct StackCount: View {
  let pile: [PullRequest]

  var body: some View {
    // The icon sits inside the text, on the same baseline as the number beside it.
    Text("\(Image(systemName: "square.stack.3d.up")) \(pile.count)").monospacedDigit()
      .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Self.color(pile))
      .hint("Stack of \(pile.count)")
  }

  /// Red when any PR failed, has conflicts or was asked for changes; amber while any still
  /// runs checks or waits on a review; green when all are ready or merging; grey otherwise.
  static func color(_ pile: [PullRequest]) -> Color {
    let statuses = pile.map(\.status)
    if statuses.contains(where: { [.failed, .conflicts, .changesRequested].contains($0) }) {
      return Palette.failed
    }
    if statuses.contains(where: { [.checking, .review, .waiting, .behind, .blocked].contains($0) })
    {
      return Palette.attention
    }
    if statuses.allSatisfy({ [.ready, .queued, .merged].contains($0) }) { return Palette.open }
    return .white.opacity(0.45)
  }
}

/// A subtle press response for list rows.
struct PressableStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.985 : 1)
      .opacity(configuration.isPressed ? 0.8 : 1)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
