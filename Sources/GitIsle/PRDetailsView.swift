import AppKit
import IslandCore
import SwiftUI

extension EnvironmentValues {
  /// What clicking a PR in a list does: open its page in the island. ⌘-click and banners still
  /// open GitHub.
  @Entry var openPullRequest: (PullRequest) -> Void = { NSWorkspace.shared.open($0.url) }
  /// Each open PR's place in its stack, by ID.
  @Entry var stackLinks: [String: PRStacks.Link] = [:]
}

/// One PR's page, in place of Activity: who opened it and who's reviewing, then the files it
/// changes beside its checks. A file opens to its diff.
struct PRDetailsView: View {
  let store: IslandStore
  let pr: PullRequest
  @Binding var contentHeight: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Files and checks share one row height, so the two columns line up.
  static let rowHeight: CGFloat = 28
  static let columnHeaderHeight: CGFloat = 36

  private var details: PullRequestDetails? { store.pullRequestDetails[pr.id] }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading
        .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 12)
      Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 28)
      Group {
        if let details {
          if let path = store.openFilePath,
            let file = details.files.first(where: { $0.path == path })
          {
            FileDiffView(store: store, file: file)
          } else {
            GeometryReader { proxy in
              HStack(alignment: .top, spacing: 0) {
                FilesColumn(store: store, pr: pr, details: details)
                  .frame(width: proxy.size.width * 0.57)
                Rectangle().fill(Palette.hairline).frame(width: 1)
                ChecksAndComments(store: store, pr: pr, details: details)
              }
            }
            .transition(.opacity)
          }
        } else if let error = store.detailsError {
          Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
            .multilineTextAlignment(.center).textSelection(.enabled).padding(.horizontal, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          // The columns' headers from what the list already knows, so loading doesn't jump.
          LoadingColumns(store: store, pr: pr)
            .transition(.opacity)
        }
      }
      .frame(maxHeight: .infinity, alignment: .top)
      // Placeholders fade into the page as it arrives; its rows then come in one by one.
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: details != nil)
    }
    // The page always takes the island's full height: loading, small, or large, so it never
    // grows or shrinks under the pointer. Past that, each column scrolls on its own.
    .onAppear { contentHeight = PRDetailsView.fillsIsland }
  }

  /// More than the island ever allows, so it opens to its limit.
  static let fillsIsland: CGFloat = 10_000

  /// Drawn from the list's copy of the PR first, then its page once read, so it doesn't jump.
  private var heading: some View {
    let head = details?.headRefName ?? pr.headRefName ?? ""
    let base = details?.baseRefName ?? pr.baseRefName ?? ""
    let additions = details?.additions ?? pr.additions
    let deletions = details?.deletions ?? pr.deletions
    let commits = details?.commitCount ?? pr.commitCount
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 10) {
        RepoAvatar(
          url: details?.authorAvatar ?? pr.authorAvatar, size: 22, circular: true,
          name: details?.author ?? pr.author
        )
        .hint(details?.author ?? pr.author ?? "")
        Text(pr.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
      }
      HStack(spacing: 14) {
        if !head.isEmpty {
          // Each branch shortens on its own, sharing the room, so the arrow always shows.
          HStack(spacing: 5) {
            GlyphView(glyph: .branch, size: 13)
            BranchChip(store: store, name: head)
            Image(systemName: "arrow.right").font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(.white.opacity(0.35))
            BranchChip(store: store, name: base)
          }
          .hint("\(head) into \(base)")
        }
        if let created = details?.createdAt ?? pr.createdAt {
          Meta(glyph: .clock) { Text(Format.age(created)) }.hint("Opened")
        }
        if let additions, let deletions {
          (Text("+\(additions)").foregroundStyle(Palette.open)
            + Text(" −\(deletions)").foregroundStyle(Palette.failed))
            .font(.system(size: 12, design: .monospaced)).fixedSize()
        }
        if let commits { Meta(glyph: .commit) { Text("\(commits)") }.hint("Commits") }
        if let details {
          Meta(glyph: .comment) { Text("\(details.commentCount)") }.hint("Comments")
            .transition(.opacity)
        }
        Spacer(minLength: 8)
        if let details { Reviewers(details: details).fixedSize().transition(.opacity) }
      }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: details != nil)
      // As tall as the reviewers' faces, so the line doesn't grow when they load.
      .frame(minHeight: 20)
      .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.5))
      StackStrip(store: store, pr: pr)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The PR's number and current state, in the state's colour. When GitHub allows a change, it
/// opens a menu of the next steps: ready for review, auto-merge, the merge queue, merge, back to
/// draft, and closing it; on a merged PR, its revert. Merging can't be undone, so its row only
/// merges once held down.
struct PRStateMenu: View {
  let store: IslandStore
  let pr: PullRequest
  @State private var hovered = false

  var body: some View {
    let state = store.pullRequestDetails[pr.id]?.actionState
    let actions = state.map(PRAction.available) ?? []
    let busy = store.isChanging(pr.id)
    if let state, !actions.isEmpty {
      DropdownButton(id: Self.dropdownID(pr)) {
        Self.sections(actions, state: state) { store.perform($0, on: pr) }
      } label: {
        WhenOpen { open in
          badge(
            glyph: look(state).glyph, text: "#\(pr.number)", color: look(state).color,
            solid: false,
            chevron: true, busy: busy, open: open)
        }
      }
      .fixedSize()
      .disabled(busy)
      .smoothHover($hovered)
      .hint("Change state")
    } else {
      badge(
        glyph: look(state).glyph,
        text: "#\(pr.number)",
        color: look(state).color, solid: false, chevron: false, busy: false
      )
      .hint(state.map(Self.stateName) ?? "")
    }
  }

  private func badge(
    glyph: Glyph, text: String, color: Color, solid: Bool, chevron: Bool, busy: Bool,
    open: Bool = false
  ) -> some View {
    HStack(spacing: 6) {
      if busy {
        ProgressView().controlSize(.mini)
      } else {
        GlyphView(glyph: glyph, size: 13)
      }
      Text(verbatim: text).monospacedDigit().lineLimit(1).fixedSize()
      if chevron {
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).opacity(0.7)
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .foregroundStyle(solid ? Color.black : color)
    .padding(.horizontal, 10).frame(height: 28)
    .background(
      Capsule().fill(solid ? color : color.opacity((hovered || open) && chevron ? 0.26 : 0.14))
    )
    .contentShape(Capsule())
  }

  /// The badge's icon and colour. They come from the page's own state, read again after each
  /// change, so the badge turns as soon as GitHub has made it, not at the list's next poll.
  /// Auto-merge looks like merging, since GitHub merges it as soon as it can.
  private func look(_ state: PRActionState?) -> (glyph: Glyph, color: Color) {
    guard let state, state.isOpen else { return (pr.glyph, pr.glyphColor) }
    let group: PRGroup =
      state.isDraft ? .draft : (state.inQueue || state.autoMergeOn) ? .merging : .open
    return (group.glyph, group.color)
  }

  /// The state as GitHub names it, where it says more than the colour does.
  static func stateName(_ state: PRActionState) -> String {
    if !state.isOpen { return state.isMerged ? "Merged" : "Closed" }
    if state.isDraft { return "Draft" }
    if state.inQueue { return "In merge queue" }
    if state.autoMergeOn { return "Auto-merge" }
    return "Open"
  }

  static func dropdownID(_ pr: PullRequest) -> String { "pr-state-\(pr.id)" }

  /// The menu's rows: each change in the colour and icon of the state it leads to. On the PR's
  /// page, where an admin can merge past the merge queue, a merge acts only once held down.
  static func sections(
    _ actions: [PRAction], state: PRActionState, hold: Bool = true,
    perform: @escaping (PRAction) -> Void
  ) -> [Dropdown.Section] {
    [
      Dropdown.Section(
        id: "actions", title: nil,
        items: actions.map { action in
          Dropdown.Item(
            id: action.rawValue, title: action.label(state: state),
            glyph: look(of: action).glyph, tint: look(of: action).color,
            detail: hold && action.needsConfirmation ? "Hold" : nil,
            holdToConfirm: hold && action.needsConfirmation
          ) {
            perform(action)
          }
        })
    ]
  }

  /// The icon and colour of the state an action leads to: for a revert, the draft it opens.
  static func look(of action: PRAction) -> (glyph: Glyph, color: Color) {
    let group: PRGroup
    switch action {
    case .readyForReview, .disableAutoMerge, .dequeue: group = .open
    case .convertToDraft, .revert: group = .draft
    case .enableAutoMerge, .enqueue: group = .merging
    case .merge: group = .merged
    case .close: return (.closed, Palette.failed)
    }
    return (group.glyph, group.color)
  }
}

/// A branch name, monospaced and shortened in the middle when the line is tight. A click
/// copies it.
private struct BranchChip: View {
  let store: IslandStore
  let name: String
  @State private var hovered = false
  @State private var copied = false
  @State private var resetTask: Task<Void, Never>?

  var body: some View {
    Button {
      store.copyBranch(name)
      withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { copied = true }
      resetTask?.cancel()
      resetTask = Task {
        do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
        withAnimation(.easeOut(duration: 0.25)) { copied = false }
      }
    } label: {
      // The name keeps its room while "Copied" shows over it, so the line doesn't jump.
      Text(verbatim: name).font(.system(size: 12, design: .monospaced)).lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(.white.opacity(hovered ? 0.9 : 0.5))
        .opacity(copied ? 0 : 1)
        .overlay {
          if copied {
            HStack(spacing: 3) {
              Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
              Text("Copied").font(.system(size: 12, weight: .medium)).fixedSize()
            }
            .foregroundStyle(.white.opacity(0.6))
            .transition(.scale(scale: 0.8).combined(with: .opacity))
          }
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(
          RoundedRectangle(cornerRadius: 4).fill(
            .white.opacity(hovered && !copied ? 0.08 : 0))
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint("Copy branch")
    .accessibilityLabel("Copy branch \(name)")
  }
}

/// A PR's failed checks: their count, and when any is a GitHub Actions job, a re-run in the
/// same red pill, so the action sits on the failures it fixes. Other apps' checks can only be
/// run again by the app that reported them, so then it's the count alone.
struct RerunFailedButton: View {
  let store: IslandStore
  let pr: PullRequest
  let checks: [Check]
  @State private var hovered = false

  var body: some View {
    let failed = checks.count { $0.outcome == .failed }
    if failed > 0 {
      let count = HStack(spacing: 4) {
        GlyphView(glyph: .failFill, size: CheckIcon.size)
        Text("\(failed)").monospacedDigit()
      }
      if Check.failedRunIDs(checks).isEmpty {
        count.foregroundStyle(Palette.failed)
          .hint("\(failed) failed")
      } else {
        let busy = store.rerunningChecks.contains(pr.id)
        Button {
          store.rerunFailedChecks(pr, checks: checks)
        } label: {
          HStack(spacing: 5) {
            count
            Rectangle().fill(Palette.failed.opacity(0.35)).frame(width: 1, height: 12)
            if busy {
              ProgressView().controlSize(.mini)
            } else {
              Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .bold))
            }
          }
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Palette.failed)
          .padding(.horizontal, 7).padding(.vertical, 3)
          .background(Capsule().fill(Palette.failed.opacity(hovered ? 0.24 : 0.14)))
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .smoothHover($hovered)
        .hint("Re-run failed jobs")
        .accessibilityLabel("\(failed) failed. Re-run the failed GitHub Actions jobs")
      }
    }
  }
}

/// An icon and a value in the line under the title.
private struct Meta<Value: View>: View {
  var glyph: Glyph?
  var systemImage: String?
  @ViewBuilder let value: Value

  var body: some View {
    HStack(spacing: 5) {
      if let glyph {
        GlyphView(glyph: glyph, size: 13)
      } else if let systemImage {
        Image(systemName: systemImage).font(.system(size: 11.5, weight: .medium))
      }
      value
    }
    .fixedSize()
  }
}

/// Everyone reviewing, as faces: a green dot approved, red asked for changes, amber still asked.
private struct Reviewers: View {
  let details: PullRequestDetails

  var body: some View {
    let reviewed = Set(details.reviews.map(\.author))
    // Newest review first, then those still asked; the first face sits on top.
    let newest = details.reviews.sorted {
      ($0.submittedAt ?? .distantPast) > ($1.submittedAt ?? .distantPast)
    }
    let people: [(name: String, avatar: URL?, color: Color, label: String)] =
      newest.map { review in
        let (label, color) = Self.describe(review.state)
        return (review.author, review.avatar, color, label)
      }
      + details.requestedReviewers.filter { !reviewed.contains($0.name) }.map {
        ($0.name, $0.avatar, Palette.attention, "review requested")
      }
    if !people.isEmpty {
      HStack(spacing: 6) {
        GlyphView(glyph: .eye, size: 13)
        HStack(spacing: -5) {
          ForEach(Array(people.prefix(5).enumerated()), id: \.offset) { index, person in
            // On white, as GitHub shows them: bots' logos are often dark and see-through.
            RepoAvatar(url: person.avatar, size: 18, circular: true, name: person.name)
              .background(Circle().fill(person.avatar == nil ? .clear : .white))
              .background(Circle().fill(.black).padding(-1.5))
              .overlay(alignment: .bottomTrailing) {
                Circle().fill(person.color).frame(width: 7, height: 7)
                  .background(Circle().fill(.black).padding(-1.5))
                  .offset(x: 2, y: 2)
              }
              .hint("\(person.name) · \(person.label)")
              .zIndex(Double(-index))
          }
        }
        if people.count > 5 {
          Text("+\(people.count - 5)").font(.system(size: 11.5)).monospacedDigit()
        }
      }
    }
  }

  static func describe(_ state: String) -> (String, Color) {
    switch state {
    case "APPROVED": ("approved", Palette.open)
    case "CHANGES_REQUESTED": ("changes requested", Palette.failed)
    case "DISMISSED": ("dismissed", .white.opacity(0.35))
    default: ("commented", .white.opacity(0.5))
    }
  }
}

/// The PRs this one sits on and those built on it, bottom first; click one to open it.
private struct StackStrip: View {
  let store: IslandStore
  let pr: PullRequest

  var body: some View {
    let link = store.stackLinks[pr.id]
    let chain = PRStacks.chain(of: pr, links: store.stackLinks)
    if chain.count > 1 || link?.mergedParent != nil {
      VStack(alignment: .leading, spacing: 6) {
        if chain.count > 1 {
          HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 12, weight: .medium))
              .foregroundStyle(.white.opacity(0.5)).hint("Stack")
            ScrollView(.horizontal) {
              HStack(spacing: 6) {
                ForEach(Array(chain.enumerated()), id: \.element.id) { index, member in
                  if index > 0 {
                    Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold))
                      .foregroundStyle(.white.opacity(0.3))
                  }
                  StackChip(pr: member, current: member.id == pr.id) {
                    withAnimation(Motion.snappy) { store.openDetails(member) }
                  }
                }
              }
            }
            .scrollIndicators(.never)
          }
        }
        if let merged = link?.mergedParent {
          Text(
            "#\(merged.number) merged, but this PR still targets its branch. Retarget it or rebase it onto \(merged.baseRefName ?? "the base branch")."
          )
          .font(.system(size: 12)).foregroundStyle(Palette.attention)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}

private struct StackChip: View {
  let pr: PullRequest
  let current: Bool
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        GlyphView(glyph: pr.glyph, size: 12).foregroundStyle(pr.glyphColor)
        Text(verbatim: "#\(pr.number)").monospacedDigit()
        if pr.state == "OPEN", let summary = pr.checkSummary, summary.failed > 0 {
          GlyphView(glyph: .failFill, size: 11).foregroundStyle(Palette.failed)
        }
      }
      .font(.system(size: 12, weight: current ? .semibold : .medium))
      .foregroundStyle(.white.opacity(current ? 1 : 0.7))
      .padding(.horizontal, 8).padding(.vertical, 3)
      .background(Capsule().fill(.white.opacity(current ? 0.16 : hovered ? 0.11 : 0.06)))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(current)
    .smoothHover($hovered)
    .hint(pr.title)
  }
}

/// A column's title with a rule to its counts, which stays put while the column scrolls.
private struct ColumnHeader<Trailing: View>: View {
  let systemImage: String
  let title: String
  @ViewBuilder let trailing: Trailing

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: systemImage).font(.system(size: 12, weight: .medium))
      Text(title)
      Rectangle().fill(Palette.hairline).frame(height: 1)
      trailing
    }
    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.45))
    .frame(height: PRDetailsView.columnHeaderHeight)
  }
}

/// A column with a header that stays put while its rows scroll.
private struct Column<Header: View, Rows: View>: View {
  @ViewBuilder let header: Header
  @ViewBuilder let rows: Rows

  var body: some View {
    VStack(spacing: 0) {
      header
      IslandScroll {
        VStack(spacing: 0) { rows }
          .padding(.bottom, 10)
      }
    }
  }
}

private struct FilesColumn: View {
  let store: IslandStore
  let pr: PullRequest
  let details: PullRequestDetails

  var body: some View {
    Column {
      ColumnHeader(systemImage: "doc", title: "Files") {
        Text("\(details.changedFiles)").monospacedDigit()
          .hint("Files changed")
      }
    } rows: {
      ForEach(
        Array(FileTree.rows(details.files, folded: store.foldedFolders).enumerated()), id: \.offset
      ) { index, row in
        Group {
          switch row.kind {
          case .folder(let name, let path, let folded):
            FolderRow(name: name, folded: folded, depth: row.depth) {
              withAnimation(Motion.snappy) { store.toggleFolder(path) }
            }
          case .file(let file):
            FileRow(file: file, depth: row.depth) {
              withAnimation(Motion.snappy) { store.openFile(file.path) }
            }
          }
        }
        .arriving(index)
      }
      if details.changedFiles > details.files.count {
        // The page reads up to 100 files; GitHub lists the rest.
        Button {
          NSWorkspace.shared.open(pr.url.appending(path: "files"))
        } label: {
          HStack(spacing: 6) {
            Text("\(details.changedFiles - details.files.count) more on GitHub")
            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
          }
          .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
          .frame(maxWidth: .infinity, minHeight: PRDetailsView.rowHeight, alignment: .leading)
          .padding(.leading, 23).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.leading, 28).padding(.trailing, 18)
    .frame(maxWidth: .infinity)
  }
}

/// How far each level of the file tree steps in.
private let treeIndent: CGFloat = 14

/// A folder in the file tree; click it to fold or unfold what's inside.
private struct FolderRow: View {
  let name: String
  let folded: Bool
  let depth: Int
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
          .foregroundStyle(.white.opacity(hovered ? 0.7 : 0.4))
          .rotationEffect(.degrees(folded ? 0 : 90)).frame(width: 10)
        Image(systemName: "folder").font(.system(size: 12.5))
          .foregroundStyle(.white.opacity(0.45))
        Text(name).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
      }
      .padding(.leading, CGFloat(depth) * treeIndent)
      .frame(height: PRDetailsView.rowHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(name)
  }
}

private struct FileRow: View {
  let file: PullRequestDetails.FileChange
  let depth: Int
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: file.symbol).font(.system(size: 12, weight: .medium))
          .foregroundStyle(file.color).frame(width: 14)
        Text(file.name).foregroundStyle(.white.opacity(0.9))
          .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 8)
        (Text("+\(file.additions)").foregroundStyle(Palette.open)
          + Text(" −\(file.deletions)").foregroundStyle(Palette.failed))
          .font(.system(size: 11.5, design: .monospaced)).fixedSize()
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.white.opacity(hovered ? 0.7 : 0.3))
      }
      // A file's icon lines up with its sibling folders' icons, past their chevrons.
      .padding(.leading, CGFloat(depth) * treeIndent + 16)
      .frame(height: PRDetailsView.rowHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(file.path)
  }
}

extension PullRequestDetails.FileChange {
  var symbol: String {
    switch kind {
    case .added: "plus.square"
    case .removed: "minus.square"
    case .renamed: "arrow.right.square"
    case .modified: "dot.square"
    }
  }

  var color: Color {
    switch kind {
    case .added: Palette.open
    case .removed: Palette.failed
    case .renamed, .modified: Palette.merging
    }
  }
}

private struct ChecksColumn: View {
  let store: IslandStore
  let pr: PullRequest
  let details: PullRequestDetails

  var body: some View {
    let checks = details.sortedChecks
    if let job = store.fullLogJob, let check = checks.first(where: { $0.jobID == job }) {
      FullLogView(store: store, pr: pr, check: check)
        .padding(.leading, 18).padding(.trailing, 28)
        .frame(maxWidth: .infinity)
    } else {
      list(checks)
    }
  }

  private func list(_ checks: [Check]) -> some View {
    Column {
      ColumnHeader(systemImage: "checkmark.circle", title: "Checks") {
        HStack(spacing: 8) {
          RerunFailedButton(store: store, pr: pr, checks: checks)
          count(checks, .running) { RunningRing(size: 11) }
          count(checks, .passed) {
            GlyphView(glyph: .checkFill, size: CheckIcon.size).foregroundStyle(Palette.open)
          }
        }
        .monospacedDigit()
        .fixedSize()
      }
    } rows: {
      if checks.isEmpty {
        Text("No checks on the latest commit").font(.system(size: 12.5))
          .foregroundStyle(.white.opacity(0.45))
          .frame(maxWidth: .infinity, minHeight: PRDetailsView.rowHeight, alignment: .leading)
      }
      ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
        CheckRow(store: store, pr: pr, check: check).arriving(index)
      }
    }
    .padding(.leading, 18).padding(.trailing, 28)
    .frame(maxWidth: .infinity)
  }

  @ViewBuilder private func count<Icon: View>(
    _ checks: [Check], _ outcome: Check.Outcome, @ViewBuilder icon: () -> Icon
  ) -> some View {
    let total = checks.count { $0.outcome == outcome }
    if total > 0 {
      let word =
        switch outcome {
        case .failed: "failed"
        case .running: "running"
        case .passed: "passed"
        case .skipped: "skipped"
        }
      HStack(spacing: 4) {
        icon()
        Text("\(total)")
      }
      .hint("\(total) \(word)")
    }
  }
}

/// Checks above, comments below, each scrolling on its own. The line between them drags to
/// give either more room; comments keep enough for a few lines and the box.
private struct ChecksAndComments: View {
  let store: IslandStore
  let pr: PullRequest
  let details: PullRequestDetails
  /// The comments' share of the column, kept between pages and launches.
  @AppStorage("commentsShare") private var share = 0.5
  @State private var dragStart: Double?

  static let minComments: CGFloat = 170
  static let minChecks: CGFloat = 90

  var body: some View {
    GeometryReader { proxy in
      let total = proxy.size.height
      let comments = Self.commentsHeight(share: share, total: total)
      VStack(spacing: 0) {
        ChecksColumn(store: store, pr: pr, details: details)
          .frame(height: max(0, total - comments - Self.handle), alignment: .top)
        DividerHandle()
          .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
              .onChanged { drag in
                let start = dragStart ?? share
                if dragStart == nil { dragStart = share }
                let height = Double(total) * start - drag.translation.height
                share =
                  Double(Self.commentsHeight(share: height / Double(total), total: total))
                  / Double(total)
              }
              .onEnded { _ in dragStart = nil }
          )
        CommentsColumn(store: store, pr: pr, details: details)
          .frame(height: comments, alignment: .top)
      }
    }
  }

  static let handle: CGFloat = 9

  /// The comments' height for a share of the column, kept between both minimums.
  static func commentsHeight(share: Double, total: CGFloat) -> CGFloat {
    let wanted = CGFloat(share) * total
    let most = max(minComments, total - minChecks - handle)
    return min(max(wanted, minComments), most)
  }
}

/// The line between checks and comments: a hairline that brightens and shows the resize
/// pointer when it can be dragged.
private struct DividerHandle: View {
  @State private var hovered = false

  var body: some View {
    Rectangle().fill(hovered ? .white.opacity(0.3) : Palette.hairline)
      .frame(height: hovered ? 2 : 1)
      .frame(maxWidth: .infinity, minHeight: ChecksAndComments.handle)
      .padding(.leading, 18).padding(.trailing, 28)
      .contentShape(Rectangle())
      .onHover { inside in
        withAnimation(Motion.hover) { hovered = inside }
        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
      }
      .onDisappear { if hovered { NSCursor.pop() } }
      .accessibilityLabel("Resize checks and comments")
  }
}

/// The conversation as a thread: oldest at the top, the latest just above the box to add one.
/// It opens scrolled to the bottom, and loads older comments as you scroll up to them.
private struct CommentsColumn: View {
  let store: IslandStore
  let pr: PullRequest
  let details: PullRequestDetails

  /// The thread's visible area, to tell when its top comes into view.
  static let space = "comments"

  var body: some View {
    let thread = store.visibleComments(pr.id)
    VStack(spacing: 0) {
      ColumnHeader(systemImage: "bubble.left", title: "Comments") {
        Text("\(max(details.commentCount, store.commentThread(pr.id).count))").monospacedDigit()
      }
      IslandScroll {
        // A plain stack: a lazy one anchored at the bottom can stay blank until the column
        // changes size.
        VStack(alignment: .leading, spacing: 0) {
          if store.hasOlderComments(pr.id) {
            // Scrolling up to here asks for the comments before these.
            ProgressView().controlSize(.small)
              .frame(maxWidth: .infinity, minHeight: PRDetailsView.rowHeight)
              .onGeometryChange(for: Bool.self) {
                $0.frame(in: .named(Self.space)).maxY > 0
              } action: { visible in
                if visible { store.showOlderComments(pr.id) }
              }
              // A fresh row after each reveal, so one still in view asks again.
              .id(thread.count)
          }
          if thread.isEmpty {
            Text("No comments yet").font(.system(size: 12.5))
              .foregroundStyle(.white.opacity(0.45))
              .frame(maxWidth: .infinity, minHeight: PRDetailsView.rowHeight, alignment: .leading)
          }
          ForEach(thread, id: \.key) { comment in
            CommentRow(comment: comment)
          }
        }
        .padding(.bottom, 6)
      }
      .coordinateSpace(.named(Self.space))
      // Opens at the latest, and stays there as comments arrive or older ones load above.
      .defaultScrollAnchor(.bottom)
      CommentComposer(store: store, pr: pr)
        .padding(.top, 6).padding(.bottom, 12)
    }
    .padding(.leading, 18).padding(.trailing, 28)
    .frame(maxWidth: .infinity)
  }
}

/// One comment or review: who, when, a review's verdict, what they said, and its reactions.
/// A long one shows its first lines and a "Read more"; the arrow opens it on GitHub.
private struct CommentRow: View {
  let comment: PullRequestDetails.Comment
  @State private var expanded = false

  /// A long comment opens to its first lines. Judged by its length rather than by laying out
  /// the whole text: bots' reports run to thousands of lines, and measuring those froze the
  /// page as it opened.
  private var long: Bool {
    comment.body.count > Self.shortLength
      || comment.body.lazy.filter(\.isNewline).count >= Self.shortLines
  }
  private static let shortLength = 240
  private static let shortLines = 4
  /// The most of a comment shown in the island; past that, GitHub has the rest.
  private static let longest = 6000

  private var shown: String {
    guard !expanded else {
      return comment.body.count > Self.longest
        ? String(comment.body.prefix(Self.longest)) + "…" : comment.body
    }
    // The first few lines only, so a long comment costs no more to draw than a short one.
    let lines = comment.body.split(separator: "\n", omittingEmptySubsequences: false)
      .prefix(Self.shortLines)
    let start = lines.joined(separator: "\n")
    return start.count > Self.shortLength + 80
      ? String(start.prefix(Self.shortLength + 80)) : start
  }

  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      RepoAvatar(url: comment.avatar, size: 18, circular: true, name: comment.author)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(comment.author).font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9)).lineLimit(1)
          if let verdict = comment.verdict {
            let approved = verdict == "APPROVED"
            Text(approved ? "Approved" : "Changes requested")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(approved ? Palette.open : Palette.failed)
              .padding(.horizontal, 6).padding(.vertical, 1)
              .background(
                Capsule().fill((approved ? Palette.open : Palette.failed).opacity(0.14))
              )
              .fixedSize()
          }
          if let date = comment.createdAt {
            Text(Format.age(date)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.35))
              .fixedSize()
          }
          Spacer(minLength: 0)
          if let url = comment.url { OpenOnGitHubButton(url: url) }
        }
        if !comment.body.isEmpty {
          Text(shown).font(.system(size: 12.5))
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(expanded ? nil : Self.shortLines).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
          if long {
            Button {
              withAnimation(Motion.snappy) { expanded.toggle() }
            } label: {
              Text(expanded ? "Show less" : "Read more")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
          }
        }
        if !comment.reactions.isEmpty {
          HStack(spacing: 4) {
            ForEach(comment.reactions, id: \.emoji) { reaction in
              HStack(spacing: 3) {
                Text(reaction.emoji).font(.system(size: 11))
                Text("\(reaction.count)").font(.system(size: 11.5, weight: .medium))
                  .monospacedDigit().foregroundStyle(.white.opacity(0.6))
              }
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(Capsule().fill(.white.opacity(0.07)))
            }
          }
          .padding(.top, 2)
        }
      }
    }
    .padding(.vertical, 8)
  }
}

/// A small arrow that opens a comment on GitHub, brighter under the pointer.
private struct OpenOnGitHubButton: View {
  let url: URL
  @State private var hovered = false

  var body: some View {
    Button {
      NSWorkspace.shared.open(url)
    } label: {
      Image(systemName: "arrow.up.right").font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(.white.opacity(hovered ? 0.8 : 0.3))
        .frame(width: 20, height: 18).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint("Open on GitHub")
  }
}

/// A box to add a comment to the PR's conversation: Return sends, Shift-Return starts a new
/// line.
private struct CommentComposer: View {
  let store: IslandStore
  let pr: PullRequest
  @State private var text = ""
  @State private var sendHovered = false
  @FocusState private var focused: Bool

  var body: some View {
    let sending = store.sendingComment == pr.id
    let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    // The button sits 4 points in from the box's top, right and bottom, with corners rounded
    // to match: the box's radius less that inset.
    HStack(alignment: .bottom, spacing: 4) {
      TextField("Add a comment", text: $text, axis: .vertical)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .lineLimit(1...5)
        .focused($focused)
        .disabled(sending)
        .onKeyPress(.return, phases: .down) { press in
          if press.modifiers.contains(.shift) { return .ignored }
          send()
          return .handled
        }
        .padding(.vertical, 4)
        .frame(minHeight: Self.button, alignment: .leading)
        .padding(.leading, 6)
      Button(action: send) {
        Group {
          if sending {
            ProgressView().controlSize(.mini)
          } else {
            Image(systemName: "arrow.up").font(.system(size: 11.5, weight: .semibold))
          }
        }
        // Grey like the island's other icon buttons: faint until there's text, a little
        // brighter under the pointer.
        .foregroundStyle(.white.opacity(empty ? 0.22 : sendHovered ? 0.7 : 0.45))
        .frame(width: Self.button, height: Self.button)
        .background(
          RoundedRectangle(cornerRadius: Self.radius - Self.inset, style: .continuous)
            .fill(.white.opacity(sendHovered && !empty ? 0.07 : 0))
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(empty || sending)
      .smoothHover($sendHovered)
      .hint("Send")
    }
    .padding(Self.inset)
    .background(
      RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        .fill(.white.opacity(focused ? 0.08 : 0.05))
    )
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }

  static let button: CGFloat = 24
  static let inset: CGFloat = 4
  static let radius: CGFloat = 10

  private func send() {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty, store.sendingComment == nil else { return }
    Task {
      if await store.addComment(body, to: pr) { text = "" }
    }
  }
}

/// A check's state, its job's name, and how long it ran. A failed Actions job opens under its
/// row to the end of its log; other checks open on GitHub.
private struct CheckRow: View {
  let store: IslandStore
  let pr: PullRequest
  let check: Check
  @State private var hovered = false
  @State private var expanded = false

  private var opensLog: Bool { check.outcome == .failed && check.jobID != nil }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        if opensLog {
          if !expanded { store.loadJobLog(check, in: pr.repository) }
          withAnimation(Motion.snappy) { expanded.toggle() }
        } else if let url = check.url {
          NSWorkspace.shared.open(url)
        }
      } label: {
        row
      }
      .buttonStyle(.plain)
      .disabled(!opensLog && check.url == nil)
      .smoothHover($hovered)
      .hint(opensLog ? (expanded ? "Hide log" : "Show log") : check.title)
      if expanded, let job = check.jobID {
        LogPreview(store: store, check: check, job: job)
          .padding(.leading, 23).padding(.top, 2).padding(.bottom, 10)
          .transition(.opacity)
      }
    }
    .onAppear {
      if opensLog, store.previewLog == check.shortTitle {
        store.loadJobLog(check, in: pr.repository)
        expanded = true
      }
    }
  }

  private var row: some View {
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
        .foregroundStyle(.white.opacity(check.outcome == .skipped ? 0.45 : 0.9)).lineLimit(1)
      Spacer(minLength: 8)
      if let time {
        Text(time).font(.system(size: 12)).monospacedDigit()
          .foregroundStyle(.white.opacity(0.4))
      }
      if opensLog {
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.white.opacity(hovered ? 0.8 : 0.4))
          .rotationEffect(.degrees(expanded ? 180 : 0))
          .frame(width: 14)
      } else if check.outcome == .failed, check.url != nil {
        Image(systemName: "arrow.up.right").font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(.white.opacity(hovered ? 0.8 : 0.4))
          .frame(width: 14)
      }
    }
    .frame(height: PRDetailsView.rowHeight)
    .contentShape(Rectangle())
  }

  private var time: String? {
    if check.outcome == .running, let started = check.startedAt {
      return Format.duration(Date().timeIntervalSince(started))
    }
    return check.duration.map(Format.duration)
  }
}

/// The end of a failed job's log, ending at the error, with ways to read the rest.
private struct LogPreview: View {
  let store: IslandStore
  let check: Check
  let job: Int

  var body: some View {
    switch store.jobLogs[job] {
    case .loaded(let log):
      VStack(alignment: .leading, spacing: 6) {
        LogLines(lines: log.tail(14))
          .padding(.horizontal, 8).padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.04)))
        HStack(spacing: 2) {
          LogIconButton(systemImage: "doc.on.doc", label: "Copy log") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(log.text, forType: .string)
          }
          LogIconButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Full log") {
            withAnimation(Motion.snappy) { store.fullLogJob = job }
          }
          Spacer()
          if let url = check.url {
            LogIconButton(glyph: .github, label: "Open on GitHub") {
              NSWorkspace.shared.open(url)
            }
          }
        }
        .padding(.horizontal, -5)
      }
    case .failed(let error):
      Text("Couldn't read the log: \(error)").font(.system(size: 12))
        .foregroundStyle(Palette.attention)
    case .loading, .none:
      ProgressView().controlSize(.small)
        .frame(maxWidth: .infinity, minHeight: PRDetailsView.rowHeight * 2)
        .accessibilityLabel("Reading the log")
    }
  }
}

/// Log lines in monospace: step names dimmed with an arrow, errors in red.
private struct LogLines: View {
  let lines: [JobLog.Line]

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(line.kind == .step ? "▸ \(line.text)" : line.text)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(
            line.kind == .error
              ? Palette.failed : .white.opacity(line.kind == .step ? 0.4 : 0.72)
          )
          .lineLimit(2).truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .textSelection(.enabled)
  }
}

/// A small grey icon button by a log, brighter under the pointer, named on hover.
private struct LogIconButton: View {
  var systemImage: String?
  var glyph: Glyph?
  let label: String
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      Group {
        if let glyph {
          GlyphView(glyph: glyph, size: 13)
        } else if let systemImage {
          Image(systemName: systemImage).font(.system(size: 11.5, weight: .medium))
        }
      }
      .foregroundStyle(.white.opacity(hovered ? 0.85 : 0.45))
      .frame(width: 26, height: 24)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(.white.opacity(hovered ? 0.07 : 0))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(label)
    .accessibilityLabel(label)
  }
}

/// A failed job's whole log in the checks box, scrolled to its error, with a way back.
private struct FullLogView: View {
  let store: IslandStore
  let pr: PullRequest
  let check: Check

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Button {
          withAnimation(Motion.snappy) { store.fullLogJob = nil }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
            GlyphView(glyph: .failFill, size: CheckIcon.size).foregroundStyle(Palette.failed)
            Text(check.shortTitle).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint("Back to checks")
        Rectangle().fill(Palette.hairline).frame(height: 1)
        if case .loaded(let log) = store.jobLogs[check.jobID ?? 0] {
          LogIconButton(systemImage: "doc.on.doc", label: "Copy log") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(log.text, forType: .string)
          }
        }
        if let url = check.url {
          LogIconButton(glyph: .github, label: "Open on GitHub") {
            NSWorkspace.shared.open(url)
          }
        }
      }
      .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.45))
      .frame(height: PRDetailsView.columnHeaderHeight)
      if case .loaded(let log) = store.jobLogs[check.jobID ?? 0] {
        ScrollViewReader { reader in
          IslandScroll {
            LazyVStack(alignment: .leading, spacing: 1) {
              ForEach(Array(log.lines.enumerated()), id: \.offset) { index, line in
                Text(line.kind == .step ? "▸ \(line.text)" : line.text)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(
                    line.kind == .error
                      ? Palette.failed : .white.opacity(line.kind == .step ? 0.4 : 0.72)
                  )
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .background(index == log.errorIndex ? Palette.failed.opacity(0.12) : .clear)
                  .id(index)
              }
            }
            .padding(8)
            .textSelection(.enabled)
          }
          .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.04)))
          .padding(.bottom, 10)
          .onAppear {
            if let error = log.errorIndex { reader.scrollTo(error, anchor: .center) }
          }
        }
      }
    }
  }
}

/// An amber ring with a moving arc, for a check still running.
struct RunningRing: View {
  var size: CGFloat = 12

  var body: some View {
    ZStack {
      Circle().stroke(Palette.merging.opacity(0.3), lineWidth: 1.8)
      Circle().trim(from: 0, to: 0.3)
        .stroke(Palette.merging, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        .phaseAnimator([0.0, 1.0]) { ring, turn in
          ring.rotationEffect(.degrees(turn * 360))
        } animation: { turn in
          turn == 1 ? .linear(duration: 1.2) : nil
        }
    }
    .frame(width: size, height: size)
  }
}

/// One file's changes across the page's width, with a way back to the files.
private struct FileDiffView: View {
  let store: IslandStore
  let file: PullRequestDetails.FileChange
  /// One column or side by side; the choice stays for the next file.
  @AppStorage("diffLayout") private var layout: DiffLayout = .unified

  enum DiffLayout: String {
    case unified, split
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          withAnimation(Motion.snappy) { store.closeFile() }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
            Text("Files")
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
              .foregroundStyle(.white.opacity(0.35))
          }
          .foregroundStyle(.white.opacity(0.5)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint("Back to the files")
        Text(file.name).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
          .truncationMode(.middle).hint(file.path)
        Rectangle().fill(Palette.hairline).frame(height: 1)
        (Text("+\(file.additions)").foregroundStyle(Palette.open)
          + Text(" −\(file.deletions)").foregroundStyle(Palette.failed))
          .font(.system(size: 12, design: .monospaced)).fixedSize()
        HStack(spacing: 2) {
          LayoutButton(systemImage: "rectangle", label: "One column", on: layout == .unified) {
            layout = .unified
          }
          LayoutButton(
            systemImage: "rectangle.split.2x1", label: "Side by side", on: layout == .split
          ) {
            layout = .split
          }
        }
      }
      .font(.system(size: 12))
      .frame(height: PRDetailsView.columnHeaderHeight)
      IslandScroll {
        content
          .padding(.bottom, 12)
      }
    }
    .padding(.horizontal, 28)
  }

  @ViewBuilder private var content: some View {
    if let patch = store.openFilePatch() {
      if patch.isEmpty {
        Text("GitHub shows no diff for this file. It may be binary or too large.")
          .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.45))
          .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
      } else {
        DiffLines(lines: Diff.lines(patch), split: layout == .split)
      }
    } else if let error = store.patchError {
      Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    } else {
      ProgressView().controlSize(.small)
        .accessibilityLabel("Loading the changes")
        // In the middle of the diff's space, not at its top.
        .frame(maxWidth: .infinity)
        .containerRelativeFrame(.vertical)
    }
  }
}

/// One file's diff, as one column of old and new lines, or side by side with the old file on
/// the left and the new on the right. Inside a changed line, the words that changed stand out.
private struct DiffLines: View {
  let lines: [Diff.Line]
  let split: Bool

  var body: some View {
    let marks = Diff.highlights(lines)
    LazyVStack(alignment: .leading, spacing: 0) {
      if split {
        ForEach(Array(Diff.split(lines).enumerated()), id: \.offset) { _, row in
          if let hunk = row.hunk {
            HunkRow(line: lines[hunk])
          } else {
            HStack(alignment: .top, spacing: 0) {
              half(row.left, number: \.oldNumber, marks: marks)
              Rectangle().fill(Palette.hairline).frame(width: 1)
              half(row.right, number: \.newNumber, marks: marks)
            }
            .fixedSize(horizontal: false, vertical: true)
          }
        }
      } else {
        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
          if line.kind == .hunk {
            HunkRow(line: line)
          } else {
            CodeLine(
              line: line, number: line.newNumber ?? line.oldNumber, segments: marks[index])
          }
        }
      }
    }
    .textSelection(.enabled)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
  }

  /// One side of a side-by-side row; empty where the other side has no counterpart.
  @ViewBuilder private func half(
    _ index: Int?, number: KeyPath<Diff.Line, Int?>, marks: [Int: [Diff.Segment]]
  ) -> some View {
    if let index {
      let line = lines[index]
      CodeLine(line: line, number: line[keyPath: number], segments: marks[index])
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DiffStyle.background(line.kind))
    } else {
      Color.white.opacity(0.025).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// "@@ -52,9 +52,21 @@ func name(" across the diff's width: only context, so one line.
private struct HunkRow: View {
  let line: Diff.Line

  var body: some View {
    Text(line.text).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
      .font(.system(size: 12, design: .monospaced))
      .padding(.leading, 66).padding(.vertical, 2).padding(.trailing, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(DiffStyle.background(.hunk))
  }
}

/// A line of code with its number and sign. Code wraps rather than scrolling sideways.
private struct CodeLine: View {
  let line: Diff.Line
  let number: Int?
  let segments: [Diff.Segment]?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(number.map(String.init) ?? "")
        .foregroundStyle(.white.opacity(0.3)).frame(width: 40, alignment: .trailing)
        .padding(.trailing, 12)
      Text(DiffStyle.sign(line.kind)).foregroundStyle(DiffStyle.signColor(line.kind))
        .frame(width: 14)
      Text(code).foregroundStyle(DiffStyle.textColor(line.kind))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.system(size: 12, design: .monospaced))
    .padding(.vertical, 2).padding(.trailing, 10)
    .background(DiffStyle.background(line.kind))
  }

  /// The line, with the words that changed on a stronger tint.
  private var code: AttributedString {
    guard let segments else { return AttributedString(line.text.isEmpty ? " " : line.text) }
    var result = AttributedString()
    for segment in segments {
      var piece = AttributedString(segment.text)
      if segment.changed { piece.backgroundColor = DiffStyle.mark(line.kind) }
      result += piece
    }
    return result
  }
}

private enum DiffStyle {
  static func sign(_ kind: Diff.Line.Kind) -> String {
    switch kind {
    case .added: "+"
    case .removed: "−"
    case .context, .hunk: ""
    }
  }

  static func signColor(_ kind: Diff.Line.Kind) -> Color {
    kind == .added ? Palette.open : kind == .removed ? Palette.failed : .clear
  }

  static func textColor(_ kind: Diff.Line.Kind) -> Color {
    switch kind {
    case .hunk: .white.opacity(0.45)
    case .added: Color(red: 0.75, green: 0.95, blue: 0.78)
    case .removed: Color(red: 1, green: 0.78, blue: 0.76)
    case .context: .white.opacity(0.85)
    }
  }

  static func background(_ kind: Diff.Line.Kind) -> Color {
    switch kind {
    case .hunk: Palette.update.opacity(0.08)
    case .added: Palette.open.opacity(0.12)
    case .removed: Palette.failed.opacity(0.12)
    case .context: .white.opacity(0.02)
    }
  }

  /// Behind the words that changed inside a changed line.
  static func mark(_ kind: Diff.Line.Kind) -> Color {
    kind == .added ? Palette.open.opacity(0.4) : Palette.failed.opacity(0.42)
  }
}

/// The two columns while the page loads: their headers with what the list already knows, and
/// a spinner in the middle of each.
private struct LoadingColumns: View {
  let store: IslandStore
  let pr: PullRequest
  /// The comments' share of the column, as the loaded page keeps it, so nothing moves.
  @AppStorage("commentsShare") private var share = 0.5

  var body: some View {
    GeometryReader { proxy in
      HStack(alignment: .top, spacing: 0) {
        VStack(spacing: 0) {
          ColumnHeader(systemImage: "doc", title: "Files") {
            if let count = pr.changedFiles { Text("\(count)").monospacedDigit() }
          }
          Spinner()
        }
        .padding(.leading, 28).padding(.trailing, 18)
        .frame(width: proxy.size.width * 0.57)
        Rectangle().fill(Palette.hairline).frame(width: 1)
        GeometryReader { column in
          let total = column.size.height
          let comments = ChecksAndComments.commentsHeight(share: share, total: total)
          VStack(spacing: 0) {
            checks
              .padding(.leading, 18).padding(.trailing, 28)
              .frame(height: max(0, total - comments - ChecksAndComments.handle), alignment: .top)
            DividerHandle()
            VStack(spacing: 0) {
              ColumnHeader(systemImage: "bubble.left", title: "Comments") { EmptyView() }
              Spinner()
              CommentComposer(store: store, pr: pr)
                .padding(.top, 6).padding(.bottom, 12)
            }
            .padding(.leading, 18).padding(.trailing, 28)
            .frame(height: comments, alignment: .top)
          }
        }
      }
    }
  }

  /// The checks' header from what the list knows, over a spinner.
  private var checks: some View {
    VStack(spacing: 0) {
      ColumnHeader(systemImage: "checkmark.circle", title: "Checks") {
        if let summary = pr.checkSummary {
          HStack(spacing: 8) {
            if summary.failed > 0 {
              HStack(spacing: 4) {
                GlyphView(glyph: .failFill, size: CheckIcon.size).foregroundStyle(Palette.failed)
                Text("\(summary.failed)")
              }
            }
            if summary.pending > 0 {
              HStack(spacing: 4) {
                RunningRing(size: 11)
                Text("\(summary.pending)")
              }
            }
            if summary.passed > 0 {
              HStack(spacing: 4) {
                GlyphView(glyph: .checkFill, size: CheckIcon.size).foregroundStyle(Palette.open)
                Text("\(summary.passed)")
              }
            }
          }
          .monospacedDigit()
        }
      }
      Spinner()
    }
  }
}

/// A small spinner in the middle of a column's space while it loads.
private struct Spinner: View {
  var body: some View {
    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

extension View {
  /// Fades a row in and lifts it into place when it first shows, a beat after the one above.
  func arriving(_ index: Int) -> some View { modifier(Arriving(index: index)) }
}

private struct Arriving: ViewModifier {
  let index: Int
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .opacity(shown || reduceMotion ? 1 : 0)
      .offset(y: shown || reduceMotion ? 0 : 5)
      .onAppear {
        guard !shown else { return }
        // Long lists stop staggering after a dozen rows, so the last ones don't lag.
        withAnimation(.easeOut(duration: 0.26).delay(Double(min(index, 12)) * 0.025)) {
          shown = true
        }
      }
  }
}

/// A plain icon choosing how a diff is laid out, bright when chosen.
private struct LayoutButton: View {
  let systemImage: String
  let label: String
  let on: Bool
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage).font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(on ? 0.9 : hovered ? 0.6 : 0.35))
        .frame(width: 28, height: 26).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(label)
  }
}
