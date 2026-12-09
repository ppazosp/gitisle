import AppKit
import Foundation
import IslandCore
import Observation
import SwiftUI
import UserNotifications

@MainActor @Observable
final class IslandStore {
  var settings: AppSettings
  private(set) var github: GitHubSnapshot?
  var githubError: String?
  var githubRefreshing = false
  private(set) var loadingMorePRs = false
  private(set) var morePRsError: String?
  var events: [IslandEvent] = []
  var recentEvent: IslandEvent?
  /// How long a banner shows.
  static let bannerSeconds = 5.0
  /// When the banner showing now arrived, so the open island can show its time running out.
  private(set) var bannerShownAt = Date.distantPast
  var expanded = false {
    didSet {
      if !expanded {
        closeChecksPreview()
        showingSettings = false
        repositoryPickerOpen = false
        dropdown = nil
        detailsID = nil
        sharing = nil
      }
    }
  }
  /// Settings replace the expanded content. They save as they change, so collapsing the island
  /// never loses an edit.
  var showingSettings = false
  /// First-run setup, shown in the expanded island until it is finished or skipped.
  var showingOnboarding = false
  /// "What's new" after an update, in place of the expanded content; nil otherwise.
  var whatsNew: WhatsNewTour?
  /// Setup or "What's new": both open the island by themselves and keep it open until done.
  var showingTour: Bool { showingOnboarding || whatsNew != nil }
  var onboardingStep: OnboardingStep = .welcome
  /// The GitHub CLI's state, checked during setup.
  var githubConnection: GitHubConnection?
  /// A menu opened from the island draws outside its shape; leaving the shape for it
  /// must not collapse the island.
  @ObservationIgnored var menuOpen = false
  /// A recorded tour drives the island itself; the pointer must not open or close it.
  @ObservationIgnored private var touring = false
  var hovered = false
  var persistenceError: String?
  var isDemo: Bool

  // Derived once per GitHub snapshot so rendering never re-filters the PR list.
  private(set) var openPRs: [PullRequest] = []
  /// Your PRs that are merging, and your PRs with checks running. These make the island live.
  private(set) var merging: [PullRequest] = []
  private(set) var checking: [PullRequest] = []
  /// The live PR the bar shows, while more than one is live.
  private var liveID: String?
  /// The pointer is on the live bar, which holds it still.
  var liveHovered = false
  /// The open checks preview, and the lists read so far, by `ChecksPreview.key`.
  var checksPreview: ChecksPreview?
  private(set) var checkLists: [String: [Check]] = [:]
  private(set) var checkListErrors: Set<String> = []
  @ObservationIgnored private var checkListTimes: [String: Date] = [:]
  @ObservationIgnored private var checksHoverTask: Task<Void, Never>?
  @ObservationIgnored private var checksRefresh: Task<Void, Never>?
  /// Notifications taken out of the inbox, by ID.
  private var dismissed = Set(UserDefaults.standard.stringArray(forKey: "inboxDismissed") ?? [])
  private(set) var repositories: [RepoSection] = []
  /// State columns for the board layout, after the repository filter.
  private(set) var sections: [PRSection] = []
  /// Each open PR's place in its stack, by ID.
  private(set) var stackLinks: [String: PRStacks.Link] = [:]
  /// Every repository with PRs in the snapshot, for the filter menu.
  private(set) var repositoryChoices: [(name: String, avatar: URL?)] = []
  /// The repositories the island is about: Activity, the live bar, banners, and notifications
  /// follow it. Empty means every repository.
  var repositoryFilter: Set<String> = IslandStore.savedRepositoryFilter() {
    didSet {
      guard repositoryFilter != oldValue else { return }
      if !isDemo {
        UserDefaults.standard.set(repositoryFilter.sorted(), forKey: "repositoryFilters")
      }
      regroup()
      repositoryFilterChanged()
    }
  }
  /// The repository picker is open over Activity.
  var repositoryPickerOpen = false
  /// A control's hover text, drawn by the island: the system's tooltips don't show in its panel.
  private(set) var hint: Hint?

  struct Hint: Hashable {
    let text: String
    /// The control's frame in the island.
    let anchor: CGRect
  }

  func showHint(_ text: String, at anchor: CGRect, inDropdown: Bool = false) {
    guard dropdown == nil || inDropdown, !text.isEmpty else { return }
    hint = Hint(text: text, anchor: anchor)
  }

  /// Hides the hint, if it's still this one: the pointer may already rest on another control.
  func hideHint(_ text: String? = nil) {
    if text == nil || hint?.text == text { hint = nil }
  }
  /// The dropdown open over the island, if any.
  var dropdown: Dropdown? {
    didSet { if dropdown != nil { closeChecksPreview() } }
  }
  /// A dropdown to open once its control is laid out: a merge asked for away from the PR's
  /// page, or, with example data, a capture.
  @ObservationIgnored var pendingDropdown: String?
  /// Example data only: a tour opens the live bar's checks preview for this
  /// `ChecksPreview.key`, and shows the inbox's ✕ as "Clear all".
  var pendingChecks: String?
  var tourClearAll = false
  /// Example data only: a check, by name, whose log shows open, for captures.
  @ObservationIgnored var previewLog: String?
  /// Example data only: a PR whose row and card show as hovered, for captures.
  @ObservationIgnored var previewHover: String?
  /// Making a share card, in place of the page it was opened from; nil otherwise.
  var sharing: ShareSession? {
    didSet { if sharing?.anchor.id != oldValue?.anchor.id { dropdown = nil } }
  }
  /// The PR whose page replaces Activity, by ID.
  private(set) var detailsID: String? {
    didSet {
      if detailsID != oldValue {
        dropdown = nil
        openFilePath = nil
        foldedFolders = []
        // Only the open PR's diffs are kept.
        filePatches = filePatches.filter { $0.key.hasPrefix("\(detailsID ?? "")@") }
        patchPages = patchPages.filter { $0.key.hasPrefix("\(detailsID ?? "")@") }
        loadDetails()
      }
    }
  }
  /// The file whose changes the open page shows, by path.
  private(set) var openFilePath: String?
  /// Folders folded in the open page's file tree, by path; every folder starts open.
  private(set) var foldedFolders: Set<String> = []
  /// Diffs read so far, by PR and head commit, then path. They're read when a file is opened,
  /// never on refresh, since a large PR's diffs run to megabytes.
  private(set) var filePatches: [String: [String: String]] = [:]
  /// The pages of files whose diffs have been read, by PR and head commit.
  @ObservationIgnored private var patchPages: [String: Set<Int>] = [:]
  private(set) var patchError: String?
  @ObservationIgnored private var patchTask: Task<Void, Never>?
  /// The diff page being read, as "key#page", so opening another file on it doesn't restart it.
  @ObservationIgnored private var patchReading: String?
  /// Pages read so far, by PR ID; an open page keeps its own fresh.
  private(set) var pullRequestDetails: [String: PullRequestDetails] = [:] {
    didSet {
      // A refresh reads only the latest ten: keep every comment read before, and the cursor
      // to the oldest of them, so the thread has no gap and nothing is read twice.
      for (id, details) in pullRequestDetails {
        guard let previous = oldValue[id], previous.comments != details.comments else { continue }
        let kept = olderComments[id]
        olderComments[id] = (
          PullRequestDetails.Comment.merge(kept?.comments ?? [], previous.comments),
          kept.map(\.cursor) ?? previous.olderCommentsCursor
        )
      }
    }
  }
  /// How many of a PR's latest comments the thread shows; scrolling up shows more, from what's
  /// already read before asking GitHub.
  private(set) var shownComments: [String: Int] = [:]
  static let commentPage = 20
  /// Comments loaded past the page's latest, per PR, and where the ones before them start.
  private(set) var olderComments:
    [String: (comments: [PullRequestDetails.Comment], cursor: String?)] =
      [:]
  /// The PR whose older comments are loading now.
  private(set) var loadingOlderComments: String?

  /// A PR's whole loaded thread, oldest first.
  func commentThread(_ id: String) -> [PullRequestDetails.Comment] {
    PullRequestDetails.Comment.merge(
      olderComments[id]?.comments ?? [], pullRequestDetails[id]?.comments ?? [])
  }

  /// The part of the thread to show: its latest comments, as many as scrolled to.
  func visibleComments(_ id: String) -> [PullRequestDetails.Comment] {
    Array(commentThread(id).suffix(shownComments[id] ?? 10))
  }

  /// Whether comments older than the shown ones remain, read already or still on GitHub.
  func hasOlderComments(_ id: String) -> Bool {
    if commentThread(id).count > (shownComments[id] ?? 10) { return true }
    if let older = olderComments[id] { return older.cursor != nil }
    return pullRequestDetails[id]?.olderCommentsCursor != nil
  }

  /// Shows the comments before the oldest shown, as the thread scrolls up to them: from those
  /// already read when there are any, otherwise from GitHub, twenty at a time.
  func showOlderComments(_ id: String) {
    let shown = shownComments[id] ?? 10
    if commentThread(id).count > shown {
      shownComments[id] = shown + Self.commentPage
      return
    }
    loadOlderComments(id) { [weak self] in
      self?.shownComments[id] = shown + Self.commentPage
    }
  }

  private func loadOlderComments(_ id: String, then show: @escaping () -> Void) {
    guard loadingOlderComments == nil, !isDemo else { return }
    let cursor = olderComments[id].map(\.cursor) ?? pullRequestDetails[id]?.olderCommentsCursor
    guard let cursor else { return }
    loadingOlderComments = id
    Task { [weak self] in
      guard let self else { return }
      defer { loadingOlderComments = nil }
      guard let page = try? await githubService.olderComments(of: id, before: cursor) else {
        return
      }
      let loaded = olderComments[id]?.comments ?? []
      olderComments[id] = (PullRequestDetails.Comment.merge(page.comments, loaded), page.cursor)
      show()
      await pace()
    }
  }
  private(set) var detailsError: String?
  @ObservationIgnored private var detailsTask: Task<Void, Never>?

  var detailsPullRequest: PullRequest? {
    detailsID.flatMap { id in github?.pullRequests.first { $0.id == id } }
  }

  /// A short confirmation in the footer, such as "Share card copied".
  private(set) var footerNote: String?
  @ObservationIgnored private var footerNoteTask: Task<Void, Never>?

  private func flash(_ note: String) {
    footerNote = note
    footerNoteTask?.cancel()
    footerNoteTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
      self?.footerNote = nil
    }
  }

  /// Copies a branch name, to check it out or paste it to an agent. The chip shows it copied.
  func copyBranch(_ name: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(name, forType: .string)
  }

  /// PRs whose failed checks are being started again, so their buttons wait.
  private(set) var rerunningChecks: Set<String> = []

  /// A failed job's log, as it loads.
  enum LogState {
    case loading
    case loaded(JobLog)
    case failed(String)
  }

  /// Failed jobs' logs, read when their check opens, by job.
  private(set) var jobLogs: [Int: LogState] = [:]
  /// The job whose whole log fills the checks box, if any.
  var fullLogJob: Int?

  /// Reads a failed job's log once, when its check opens; it doesn't change after the job ends.
  func loadJobLog(_ check: Check, in repository: String) {
    guard let job = check.jobID else { return }
    if case .loaded = jobLogs[job] { return }
    if case .loading = jobLogs[job] { return }
    guard !isDemo else {
      jobLogs[job] = .loaded(JobLog(raw: Self.demoLog))
      return
    }
    // Logs can be long; past 30, forget the read ones other than the one filling the box.
    if jobLogs.count >= 30 {
      jobLogs = jobLogs.filter { key, state in
        if case .loading = state { return true }
        return key == fullLogJob
      }
    }
    jobLogs[job] = .loading
    Task { [weak self] in
      guard let self else { return }
      do {
        let log = try await githubService.jobLog(repository: repository, jobID: job)
        withAnimation(Motion.snappy) { jobLogs[job] = .loaded(log) }
      } catch {
        jobLogs[job] = .failed(error.localizedDescription)
      }
    }
  }

  /// Example data only: a failed test run's log.
  private static let demoLog = """
    ##[group]Run swift test
    swift test
    ##[endgroup]
    Building for debugging...
    Test Suite 'All tests' started
    ✔ CacheTests.testWarmStart (0.012s)
    ✔ CacheTests.testEviction (0.004s)
    ✘ CacheTests.testExpiry (0.031s)
    Sources/Core/Cache.swift:88: error: XCTAssertEqual failed: ("nil") is not equal to ("warm")
    ✔ LoaderTests.testRetry (0.020s)
    Executed 48 tests, with 1 failure in 2.41s
    ##[error]Process completed with exit code 1.
    """

  /// Runs a PR's failed Actions jobs again, as GitHub's "Re-run failed jobs" does, then reads
  /// its checks again once GitHub has queued them.
  func rerunFailedChecks(_ pr: PullRequest, checks: [Check]) {
    let runs = Check.failedRunIDs(checks)
    guard !runs.isEmpty, !rerunningChecks.contains(pr.id) else { return }
    guard !isDemo else { return flash("Re-running failed checks") }
    rerunningChecks.insert(pr.id)
    Task { [weak self] in
      guard let self else { return }
      do {
        try await githubService.rerunFailedJobs(repository: pr.repository, runIDs: runs)
        flash(runs.count == 1 ? "Re-running failed checks" : "Re-running \(runs.count) workflows")
        // GitHub takes a moment to reset the runs; reading at once would still show them failed.
        try? await Task.sleep(for: .seconds(3))
        rerunningChecks.remove(pr.id)
        for queue in [false, true] { checkListTimes[ChecksPreview.key(pr.id, queue: queue)] = nil }
        if checksPreview?.prID == pr.id { loadChecks(pr, queue: false) }
        if detailsID == pr.id { loadDetails() }
      } catch {
        rerunningChecks.remove(pr.id)
        flash("Couldn't re-run: \(error.localizedDescription)")
      }
    }
  }

  /// The PRs whose state GitHub is changing now, so their buttons wait. Each PR waits only for
  /// its own change, and away from the PR's page only until GitHub has taken it.
  private(set) var changing: Set<String> = []

  func isChanging(_ id: String) -> Bool { changing.contains(id) }

  /// Each PR's latest change, so only its answer updates what's shown: an earlier change's
  /// read, coming back later, would show the PR as it was in between.
  @ObservationIgnored private var latestChange: [String: Int] = [:]

  /// Changes a PR's state on GitHub: ready for review, draft, auto-merge, the merge queue, a
  /// merge, or closing it; or reverts a merged PR, which opens a draft PR that undoes it. Merging
  /// can't be undone, so on the PR's page its menu row only acts once held down (see
  /// `PickerRow`). Away from the PR's page (`fromPage` false), it goes by the list's read of the
  /// PR and never merges past a merge queue.
  ///
  /// The change shows at once, in the list and on the board, and what you can do next is
  /// predicted, so the PR can be changed again straight away; GitHub's read replaces the
  /// prediction when it comes back, and a refusal undoes both.
  func perform(_ action: PRAction, on pr: PullRequest, fromPage: Bool = true) {
    let state = fromPage ? pullRequestDetails[pr.id]?.actionState : quickActionState(of: pr)
    // Away from the page, what was read may have gone stale since the menu or drop used it.
    if state == nil, !fromPage { return flash("Couldn't read #\(pr.number) from GitHub") }
    guard let state, !changing.contains(pr.id),
      (fromPage ? PRAction.available(state) : PRAction.quick(state)).contains(action)
    else { return }
    let before = (expected: expected[pr.id], read: quickActionStates[pr.id])
    let change = (latestChange[pr.id] ?? 0) + 1
    latestChange[pr.id] = change
    // The PR moves at once. A merge, which can't be undone, shows as merging until GitHub has
    // made it, and as merged only then.
    // A revert leaves this PR as it is: its change is the new PR, which the list shows once
    // GitHub has opened it.
    if action == .merge {
      expectMerging(pr)
    } else if action != .revert {
      expect(action, on: pr)
      quickActionStates[pr.id] = .init(state: state.after(action), readAt: Date())
    }
    // Example data: the change takes a moment, as it does on GitHub.
    guard !isDemo else {
      changing.insert(pr.id)
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(1.5))
        guard let self else { return }
        if action == .merge { expect(action, on: pr) }
        withAnimation(Motion.snappy) { _ = changing.remove(pr.id) }
        flash(action == .revert ? Self.reverted(pr, by: nil) : action.done)
      }
      return
    }
    changing.insert(pr.id)
    Task { [weak self] in
      guard let self else { return }
      do {
        let opened = try await githubService.perform(action, on: pr, state: state)
        if action == .revert {
          withAnimation(Motion.snappy) { _ = changing.remove(pr.id) }
          flash(Self.reverted(pr, by: opened))
          await refreshGitHub()
          return
        }
        if action == .merge { expect(action, on: pr) }
        // Away from the page, the PR is free again as soon as GitHub has the change.
        if !fromPage { changing.remove(pr.id) }
        // GitHub's background merge takes a moment: ask again, briefly, until it shows the
        // change. The page keeps its spinner until then, so its badge turns the moment it does.
        var details: PullRequestDetails?
        var fresh: PRActionState?
        var tries = 0
        repeat {
          if tries > 0 {
            do { try await Task.sleep(for: .seconds(2)) } catch { break }
          }
          if fromPage {
            details = (try? await githubService.details(of: pr)) ?? details
            fresh = details?.actionState
          } else {
            fresh = (try? await githubService.actionStates(of: [pr.id]))?[pr.id] ?? fresh
          }
          tries += 1
        } while fresh == state && tries < 5
        withAnimation(Motion.snappy) {
          if let details { pullRequestDetails[pr.id] = details }
          if let fresh, latestChange[pr.id] == change {
            quickActionStates[pr.id] = .init(state: fresh, readAt: Date())
            // GitHub's own word on the change, which the list's search may not have yet.
            if fresh.isOpen, let shown = expected[pr.id] {
              expected[pr.id]?.pr = shown.pr.with(
                fresh, queuePosition: nextQueuePosition(in: pr.repository))
              regroup()
            }
          }
          changing.remove(pr.id)
        }
        flash(action.done)
      } catch {
        withAnimation(Motion.snappy) {
          if latestChange[pr.id] == change {
            expected[pr.id] = before.expected
            quickActionStates[pr.id] = before.read
            regroup()
          }
          changing.remove(pr.id)
        }
        flash(
          "Couldn't \(action.label(state: state).lowercased()): \(error.localizedDescription)"
        )
      }
      // The list too, so it catches up with the change.
      await refreshGitHub()
    }
  }

  /// The footer's word once a revert's PR is open.
  static func reverted(_ pr: PullRequest, by number: Int?) -> String {
    number.map { "Opened #\($0), a draft that reverts #\(pr.number)" }
      ?? "Opened a draft that reverts #\(pr.number)"
  }

  /// What you can do to each open or merged PR, read for all of them in one query, so the
  /// list's menus and the board have it before they're used.
  private(set) var quickActionStates: [String: QuickActionState] = [:]
  @ObservationIgnored private var quickActionStatesReadAt: Date?
  @ObservationIgnored private var quickActionStatesTask: Task<Void, Never>?

  struct QuickActionState: Equatable {
    var state: PRActionState
    var readAt: Date
  }

  /// A PR's state for its menus away from its page: the newer of its page's read and the
  /// list's, and only while it agrees with the list, so a menu never offers a change GitHub
  /// has moved past.
  func quickActionState(of pr: PullRequest) -> PRActionState? {
    let page = pullRequestDetails[pr.id].flatMap { details in
      details.actionState.map { QuickActionState(state: $0, readAt: details.fetchedAt) }
    }
    let read = [page, quickActionStates[pr.id]].compactMap(\.self).max { $0.readAt < $1.readAt }
    guard let state = read?.state, state.isOpen == (pr.state == "OPEN"),
      state.isDraft == pr.isDraft, state.headOID == pr.headOID,
      state.inQueue == (pr.queuePosition != nil), state.autoMergeOn == pr.autoMerge
    else { return nil }
    return state
  }

  /// Reads what you can do to the open PRs, and to the merged ones the list shows, which can
  /// only be reverted, at most every 15 seconds, when one has nothing read or what was read is
  /// over two minutes old. Merges further back stay unread: they can run to hundreds.
  func refreshQuickActionStates() {
    let shownMerged = Set(
      repositories.lazy.flatMap(\.pullRequests).filter { $0.state == "MERGED" }.map(\.id))
    let prs = (github?.pullRequests ?? []).filter {
      $0.state == "OPEN" || shownMerged.contains($0.id)
    }
    guard !prs.isEmpty, quickActionStatesTask == nil else { return }
    let age = quickActionStatesReadAt.map { Date().timeIntervalSince($0) } ?? .infinity
    guard age > 15, age > 120 || prs.contains(where: { quickActionState(of: $0) == nil })
    else { return }
    quickActionStatesTask = Task { [weak self] in
      await self?.readQuickActionStates(prs)
      self?.quickActionStatesTask = nil
    }
  }

  private func readQuickActionStates(_ prs: [PullRequest]) async {
    let now = Date()
    if isDemo {
      for pr in prs {
        if let state = demoDetails(pr.id)?.actionState {
          quickActionStates[pr.id] = .init(state: state, readAt: now)
        }
      }
      quickActionStatesReadAt = now
      return
    }
    guard canRefreshGitHub else { return }
    do {
      let states = try await githubService.actionStates(of: prs.map(\.id))
      quickActionStates = states.mapValues { .init(state: $0, readAt: now) }
      quickActionStatesReadAt = now
      await pace()
    } catch {
      // Tried now: the next try waits its turn rather than following every hover.
      quickActionStatesReadAt = now
      await pace(after: error)
    }
  }

  /// A PR's state for a change asked for away from its page, read now if the list's read
  /// doesn't have it.
  private func readQuickActionState(of pr: PullRequest) async -> PRActionState? {
    if let state = quickActionState(of: pr) { return state }
    let read =
      isDemo
      ? demoDetails(pr.id)?.actionState
      : canRefreshGitHub ? try? await githubService.actionStates(of: [pr.id])[pr.id] : nil
    // Kept, so the change made with it finds it too.
    guard let state = read else { return nil }
    quickActionStates[pr.id] = .init(state: state, readAt: Date())
    return quickActionState(of: pr)
  }

  /// What a drop on a board column did, so the card lands there or goes back.
  enum MoveOutcome { case moved, stays }

  /// Moves a PR to a board column by making the change that leads there, if GitHub allows it.
  /// With what GitHub allows already read, the PR moves at once; otherwise it's read first,
  /// while the card waits where it was dropped. A merge lands in the merging column, spinning,
  /// and moves to merged once GitHub has made it.
  func move(_ pr: PullRequest, to group: PRGroup) async -> MoveOutcome {
    guard pr.state == "OPEN", pr.boardGroup != group else { return .stays }
    if changing.contains(pr.id) {
      flash("Still changing #\(pr.number)")
      return .stays
    }
    guard let state = await readQuickActionState(of: pr) else {
      flash("Couldn't read #\(pr.number) from GitHub")
      return .stays
    }
    guard let action = PRAction.move(to: group, state: state) else {
      flash(Self.cantMove(pr, to: group, state: state))
      return .stays
    }
    perform(action, on: pr, fromPage: false)
    return expected[pr.id] == nil ? .stays : .moved
  }

  /// PRs as a change just made leaves them, until GitHub's list catches up: the list comes from
  /// its search, which takes a while. The list takes over once its read of the PR is newer than
  /// the change, whatever it says (someone may have changed the PR since), when the change
  /// fails, or after two minutes.
  @ObservationIgnored private var expected: [String: ExpectedPR] = [:]

  private struct ExpectedPR {
    var pr: PullRequest
    var since: Date
  }

  private func expect(_ action: PRAction, on pr: PullRequest) {
    let current = shownPullRequests().first { $0.id == pr.id } ?? pr
    withAnimation(Motion.snappy) {
      expected[pr.id] = .init(
        pr: current.after(action, queuePosition: nextQueuePosition(in: pr.repository)),
        // The latest change's time: a list read newer than an earlier change but older than
        // this one would show the PR without it.
        since: Date())
      regroup()
    }
  }

  /// A merge asked of GitHub and not yet answered: the PR waits in the merging column.
  private func expectMerging(_ pr: PullRequest) {
    var current = shownPullRequests().first { $0.id == pr.id } ?? pr
    current.mergeRequested = true
    current.mergingSince = current.mergingSince ?? Date()
    withAnimation(Motion.snappy) {
      expected[pr.id] = .init(pr: current, since: Date())
      regroup()
    }
  }

  /// The end of a repository's merge queue, as far as the list knows.
  private func nextQueuePosition(in repository: String) -> Int {
    let queued = (github?.pullRequests ?? []).filter { $0.repository == repository }
    return (queued.compactMap(\.queuePosition).max() ?? 0) + 1
  }

  /// The list as the island shows it: GitHub's, with the changes it hasn't caught up with yet.
  private func shownPullRequests() -> [PullRequest] {
    let all = github?.pullRequests ?? []
    guard !expected.isEmpty else { return all }
    let now = Date()
    return all.map { pr in
      guard let shown = expected[pr.id] else { return pr }
      if pr.updatedAt > shown.since || now.timeIntervalSince(shown.since) > 120 {
        expected[pr.id] = nil
        return pr
      }
      return shown.pr
    }
  }

  /// Why a PR can't go to a column now, with the step that would let it.
  static func cantMove(_ pr: PullRequest, to group: PRGroup, state: PRActionState) -> String {
    if state.isDraft, group != .open { return "Mark #\(pr.number) ready for review first" }
    if state.inQueue, group == .draft { return "Remove #\(pr.number) from the queue first" }
    if group == .merging, state.autoMergeOn {
      return "#\(pr.number) merges once its checks and reviews pass"
    }
    return "GitHub doesn't let you move #\(pr.number) to \(group.label) now"
  }

  /// The PR a comment is being sent to now, so its box waits.
  private(set) var sendingComment: String?

  /// Adds a comment to a PR's conversation, then reads the page again so it shows. Whether
  /// GitHub took it, so the box keeps the text when it didn't.
  func addComment(_ body: String, to pr: PullRequest) async -> Bool {
    guard sendingComment == nil else { return false }
    guard !isDemo else {
      flash("Comment sent")
      return true
    }
    sendingComment = pr.id
    defer { sendingComment = nil }
    do {
      try await githubService.addComment(body, to: pr.id)
      if let fresh = try? await githubService.details(of: pr) {
        withAnimation(Motion.snappy) { pullRequestDetails[pr.id] = fresh }
      }
      flash("Comment sent")
      return true
    } catch {
      flash("Couldn't send the comment: \(error.localizedDescription)")
      return false
    }
  }

  /// A PR's share card as a PNG, reading its page first if it hasn't been.
  func shareCard(for pr: PullRequest) async -> Data? {
    var details = pullRequestDetails[pr.id]
    if details == nil {
      details = isDemo ? demoDetails(pr.id) : try? await githubService.details(of: pr)
      if let details { pullRequestDetails[pr.id] = details }
    }
    guard let details else {
      flash("Couldn't make the share card")
      return nil
    }
    // The card renders at once, so its pictures are read first.
    async let repoImage = Self.image(pr.ownerAvatar)
    async let authorImage = Self.image(details.authorAvatar)
    let card = ShareCard(
      pr: pr, details: details, repoImage: await repoImage, authorImage: await authorImage)
    guard let png = card.png() else {
      flash("Couldn't make the share card")
      return nil
    }
    return png
  }

  private static func image(_ url: URL?) async -> NSImage? {
    guard let url, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
    return NSImage(data: data)
  }

  /// Opens the share page for a PR: its own card, or a picker of the repository's merged PRs
  /// to make one card of several, with this one picked.
  func startSharing(_ pr: PullRequest, several: Bool) {
    repositoryPickerOpen = false
    // The page opens once what it first shows is ready: the card's pictures and page, or the
    // picker's list when the app already has it. Opening first and filling in after made it
    // flash and jump.
    Task {
      var session = ShareSession(anchor: pr, several: several)
      async let repo = shareImage(pr.ownerAvatar)
      async let author = shareImage(pr.authorAvatar)
      if several {
        session.candidates = knownShareCandidates(for: session)
      } else if pullRequestDetails[pr.id] == nil {
        let details = isDemo ? demoDetails(pr.id) : try? await githubService.details(of: pr)
        if let details {
          pullRequestDetails[pr.id] = details
        } else {
          session.error = "Couldn't read the pull request."
        }
      }
      (session.repoImage, session.authorImage) = await (repo, author)
      withAnimation(Motion.snappy) { sharing = session }
      if several, session.candidates == nil { await loadShareCandidates() }
    }
  }

  /// Leaves sharing from any step, back to the page it was opened from.
  func closeSharing() {
    withAnimation(Motion.snappy) { sharing = nil }
  }

  /// Back one step: from the card to the picker, or out of sharing.
  func shareBack() {
    withAnimation(Motion.snappy) {
      if sharing?.step == .card, sharing?.several == true {
        sharing?.forward = false
        sharing?.step = .pick
      } else {
        sharing = nil
      }
    }
  }

  /// Merged PRs read for the share picker, by repository and author, with the day each read
  /// reaches back to and when it was made. A merged PR doesn't change, so a recent read
  /// covers any shorter window; an older one may miss PRs merged since.
  @ObservationIgnored private var mergedReads:
    [String: (since: Date, readAt: Date, pulls: [PullRequest])] = [:]
  /// The paths merged PRs changed, by ID, read for share cards.
  @ObservationIgnored private var mergedFiles: [String: [String]] = [:]

  /// The author's PRs merged into the repository in the session's window: what
  /// `knownShareCandidates` has, or else read from GitHub.
  func loadShareCandidates() async {
    guard let session = sharing else { return }
    if let known = knownShareCandidates(for: session) {
      withAnimation(Motion.snappy) { sharing?.candidates = known }
      return
    }
    let anchor = session.anchor
    let days = session.days
    sharing?.candidates = nil
    sharing?.error = nil
    do {
      let since = Self.shareSince(days: days)
      let author = anchor.author ?? github?.login ?? ""
      let read = try await githubService.mergedPullRequests(
        in: anchor.repository, author: author, since: since)
      let key = "\(anchor.repository)|\(author)"
      // A wider read that's still fresh stays: a narrower one finishing late can't replace it.
      let kept = mergedReads[key]
      let keepWider =
        kept.map { $0.since < since && $0.readAt > Date().addingTimeInterval(-600) } ?? false
      if !keepWider { mergedReads[key] = (since, Date(), read) }
      guard sharing?.anchor.id == anchor.id, sharing?.days == days,
        let session = sharing, let known = knownShareCandidates(for: session)
      else { return }
      withAnimation(Motion.snappy) { sharing?.candidates = known }
    } catch {
      guard sharing?.anchor.id == anchor.id else { return }
      sharing?.error = error.localizedDescription
    }
  }

  private static func shareSince(days: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
  }

  /// The author's PRs merged into the repository in the session's window, from what the app
  /// already has when that reaches back far enough, or from a recent read; nil when only
  /// GitHub knows. The PR sharing started from is always on it.
  private func knownShareCandidates(for session: ShareSession) -> [PullRequest]? {
    let anchor = session.anchor
    let since = Self.shareSince(days: session.days)
    let repository = anchor.repository
    let author = anchor.author ?? github?.login ?? ""
    func merged(_ pulls: [PullRequest]) -> [PullRequest] {
      pulls.filter {
        $0.repository == repository && $0.author == author
          && ($0.mergedAt.map { $0 >= since } ?? false)
      }
    }
    var pulls: [PullRequest]
    if isDemo {
      let demo = demoMergedPullRequests(in: repository, since: since)
      mergedFiles.merge(demo.files) { _, new in new }
      pulls = demo.pullRequests
    } else if let read = mergedReads["\(repository)|\(author)"], read.since <= since,
      read.readAt > Date().addingTimeInterval(-600)
    {
      pulls = merged(read.pulls)
    } else if let github, github.login == author, coversMerges(since: since, in: github) {
      pulls = merged(github.pullRequests)
    } else {
      return nil
    }
    if anchor.mergedAt != nil, !pulls.contains(where: { $0.id == anchor.id }) {
      pulls.append(anchor)
    }
    return pulls.sorted { ($0.mergedAt ?? $0.updatedAt) > ($1.mergedAt ?? $1.updatedAt) }
  }

  /// Whether the merged PRs the app has loaded include every one merged since a day: the
  /// history is read newest first, so it does once its oldest reaches back that far.
  private func coversMerges(since: Date, in snapshot: GitHubSnapshot) -> Bool {
    if snapshot.mergedHistory != nil, snapshot.mergedHistory?.nextCursor == nil { return true }
    let oldest = snapshot.pullRequests.filter { $0.mergedAt != nil }.map(\.updatedAt).min()
    return oldest.map { $0 <= since } ?? false
  }

  /// From the picker to the card, reading the changed files of picked PRs that haven't been,
  /// so the card counts each file once.
  func shareNext() {
    withAnimation(Motion.snappy) {
      sharing?.forward = true
      sharing?.step = .card
    }
    guard let session = sharing else { return }
    for pr in session.pickedPullRequests where mergedFiles[pr.id] == nil {
      if let files = pullRequestDetails[pr.id]?.files, files.count == pr.changedFiles {
        mergedFiles[pr.id] = files.map(\.path)
      }
    }
    sharing?.files = mergedFiles
    // Files being read already, from going to the card, back and on again, aren't asked twice.
    let missing = session.pickedPullRequests.map(\.id).filter {
      mergedFiles[$0] == nil && !readingFiles.contains($0)
    }
    guard !missing.isEmpty, !isDemo else { return }
    let anchor = session.anchor.id
    readingFiles.formUnion(missing)
    Task {
      defer { readingFiles.subtract(missing) }
      guard let read = try? await githubService.filePaths(of: missing) else { return }
      // Paths are small, but a long session of large groups adds up.
      if mergedFiles.count > 3_000 { mergedFiles.removeAll() }
      mergedFiles.merge(read) { _, new in new }
      guard sharing?.anchor.id == anchor else { return }
      sharing?.files = mergedFiles
    }
  }

  /// Picked PRs whose files are being read, so a second Next doesn't read them again.
  @ObservationIgnored private var readingFiles: Set<String> = []

  /// Pictures share cards draw, by address, so a second card doesn't wait for them.
  @ObservationIgnored private var shareImages: [URL: NSImage] = [:]

  /// A picture a card draws, read before it renders since a renderer can't wait for it.
  private func shareImage(_ url: URL?) async -> NSImage? {
    guard let url else { return nil }
    if let image = shareImages[url] { return image }
    let image = await Self.image(url)
    // Two pictures a card; a few dozen covers every card in a session.
    if shareImages.count >= 40 { shareImages.removeAll() }
    shareImages[url] = image
    return image
  }

  /// The card the share page shows, as a view: the PR's own, or the picked PRs' together.
  func shareCardView() -> AnyView? {
    guard let session = sharing else { return nil }
    if !session.several {
      guard let details = pullRequestDetails[session.anchor.id] else { return nil }
      return AnyView(
        ShareCard(
          pr: session.anchor, details: details, repoImage: session.repoImage,
          authorImage: session.authorImage))
    }
    let picked = session.pickedPullRequests
    guard !picked.isEmpty else { return nil }
    let authors = Set(picked.compactMap(\.author))
    let author = session.anchor.author ?? picked.first?.author ?? ""
    return AnyView(
      StackShareCard(
        pullRequests: picked, headline: session.title,
        repoImage: session.repoImage,
        author: authors.count > 1 ? "\(author) and \(authors.count - 1) more" : author,
        authorImage: session.authorImage, filesTouched: session.filesTouched))
  }

  /// Whether the share page has a card to copy or save, without building it.
  var shareCardReady: Bool {
    guard let session = sharing else { return false }
    return session.several
      ? !session.pickedPullRequests.isEmpty : pullRequestDetails[session.anchor.id] != nil
  }

  /// The card as a PNG, at twice its size.
  func shareCardPNG() -> Data? {
    guard let view = shareCardView() else { return nil }
    let renderer = ImageRenderer(content: view.frame(width: 1200, height: 630))
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }

  /// Puts the card on the clipboard as an image.
  /// Puts the card on the clipboard as an image; whether it did.
  @discardableResult func copyShare() -> Bool {
    guard let png = shareCardPNG() else {
      flash("Couldn't make the share card")
      return false
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(png, forType: .png)
    flash("Share card copied")
    return true
  }

  /// Writes the card to Downloads, under a name not taken yet; whether it did. A save panel
  /// would open behind the island, which sits above every window, and block the app.
  @discardableResult func saveShare() -> Bool {
    guard let session = sharing, let png = shareCardPNG(),
      let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    else {
      flash("Couldn't make the share card")
      return false
    }
    let name = (session.fileName as NSString).deletingPathExtension
    var file = folder.appending(path: "\(name).png")
    var copy = 2
    while FileManager.default.fileExists(atPath: file.path) {
      file = folder.appending(path: "\(name) \(copy).png")
      copy += 1
    }
    do {
      try png.write(to: file, options: .withoutOverwriting)
      flash("Saved to Downloads as \(file.lastPathComponent)")
      return true
    } catch {
      flash("Couldn't save the share card")
      return false
    }
  }

  func openDetails(_ pr: PullRequest) {
    repositoryPickerOpen = false
    detailsID = pr.id
  }

  func closeDetails() {
    detailsID = nil
    pendingDropdown = nil
  }

  /// Where a PR's diffs are kept: a new commit changes them.
  static func patchKey(_ pr: PullRequest) -> String { "\(pr.id)@\(pr.headOID)" }

  /// Whether the open file's diff has been read: nil while it loads, and an empty string for a
  /// file GitHub shows no diff for, such as a binary or very large one.
  func openFilePatch() -> String? {
    guard let pr = detailsPullRequest, let path = openFilePath else { return nil }
    let key = Self.patchKey(pr)
    if let patch = filePatches[key]?[path] { return patch }
    guard let page = patchPage(of: path, in: pr), patchPages[key]?.contains(page) == true else {
      return nil
    }
    return ""
  }

  func openFile(_ path: String) {
    openFilePath = path
    patchError = nil
    guard let pr = detailsPullRequest, let page = patchPage(of: path, in: pr) else { return }
    let key = Self.patchKey(pr)
    guard patchPages[key]?.contains(page) != true else { return }
    if isDemo {
      filePatches[key, default: [:]][path] = Self.demoPatch
      patchPages[key, default: []].insert(page)
      return
    }
    // Another file on the page being read already: that read brings this one too.
    let request = "\(key)#\(page)"
    guard patchReading != request else { return }
    patchTask?.cancel()
    patchReading = request
    patchTask = Task { [weak self] in
      guard let self else { return }
      defer { if patchReading == request { patchReading = nil } }
      do {
        let patches = try await githubService.patches(
          repository: pr.repository, number: pr.number, page: page)
        guard !Task.isCancelled else { return }
        filePatches[key, default: [:]].merge(patches) { _, new in new }
        patchPages[key, default: []].insert(page)
      } catch {
        guard !Task.isCancelled else { return }
        if openFilePath == path { patchError = error.localizedDescription }
      }
    }
  }

  func toggleFolder(_ path: String) {
    if foldedFolders.remove(path) == nil { foldedFolders.insert(path) }
  }

  func closeFile() {
    patchTask?.cancel()
    patchReading = nil
    openFilePath = nil
    patchError = nil
  }

  /// GitHub lists a PR's files in the same order for GraphQL and REST, 100 to a REST page.
  private func patchPage(of path: String, in pr: PullRequest) -> Int? {
    guard let index = pullRequestDetails[pr.id]?.files.firstIndex(where: { $0.path == path })
    else { return nil }
    return index / 100 + 1
  }

  /// Reads the open page, then again every 10 seconds while the PR is active and every minute
  /// otherwise, for about a point each.
  private func loadDetails() {
    detailsTask?.cancel()
    detailsError = nil
    guard let id = detailsID else { return }
    if isDemo {
      // `--loading` captures the page while it loads.
      if CommandLine.arguments.contains("--loading") { return }
      // A tour shows the page loading, as it does against GitHub.
      guard touring else {
        pullRequestDetails[id] = demoDetails(id)
        return
      }
      detailsTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(0.9))
        guard let self, !Task.isCancelled, detailsID == id else { return }
        withAnimation(Motion.morph) { pullRequestDetails[id] = demoDetails(id) }
      }
      return
    }
    detailsTask = Task { [weak self] in
      // Back on a page read moments ago: what's shown is still fresh, so wait out the rest of
      // the refresh interval instead of spending a point on the same answer.
      if let self, let pr = detailsPullRequest, pr.id == id,
        let last = pullRequestDetails[id]?.fetchedAt
      {
        guard let interval = detailsRefreshInterval(pr) else {
          // A merged or closed page read in the last 10 minutes is still right; older, it's read
          // once more below.
          if Date().timeIntervalSince(last) < 600 { return }
          return await readDetailsOnce(id)
        }
        let delay = PullRequestDetails.refetchDelay(fetchedAt: last, interval: interval)
        if delay > 0 {
          do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        }
      }
      while !Task.isCancelled {
        guard let self, let pr = detailsPullRequest, pr.id == id else { return }
        // The share page covers the PR page: wait, and read it again once it shows.
        if sharing != nil {
          do { try await Task.sleep(for: .seconds(1)) } catch { return }
          continue
        }
        do {
          // The first read of a page takes a hundred comments; refreshes, the latest ten.
          let first = pullRequestDetails[id] == nil && olderComments[id] == nil
          let details = try await githubService.details(of: pr, comments: first ? 100 : 10)
          guard !Task.isCancelled else { return }
          pullRequestDetails[id] = details
          detailsError = nil
        } catch {
          if pullRequestDetails[id] == nil { detailsError = error.localizedDescription }
        }
        await pace()
        // A merged or closed PR's page is read once; it barely changes after that.
        guard let interval = detailsRefreshInterval(pr) else { return }
        do { try await Task.sleep(for: .seconds(interval)) } catch { return }
      }
    }
  }

  /// Reads a merged or closed PR's page once, while it's still the one open.
  private func readDetailsOnce(_ id: String) async {
    guard let pr = detailsPullRequest, pr.id == id,
      let details = try? await githubService.details(of: pr, comments: 10),
      detailsID == id
    else { return }
    pullRequestDetails[id] = details
  }

  /// How often an open page reads its PR again: as the active refresh setting while checks run
  /// or it merges, never faster than 10 seconds; every 30 seconds after a recent change; once a
  /// minute for a quiet open PR; and not again for a merged or closed one.
  private func detailsRefreshInterval(_ pr: PullRequest) -> TimeInterval? {
    switch pr.refreshPace() {
    case .fast: max(settings.activeRefreshSeconds, 10)
    case .steady: 30
    case nil: pr.state == "OPEN" ? 60 : nil
    }
  }

  private static func savedRepositoryFilter() -> Set<String> {
    let defaults = UserDefaults.standard
    if let saved = defaults.stringArray(forKey: "repositoryFilters") { return Set(saved) }
    // Earlier versions kept one repository.
    return defaults.string(forKey: "repositoryFilter").map { [$0] } ?? []
  }

  /// Whether the repository filter lets this repository through. Events saved before they
  /// named their repository always pass.
  func shows(_ repository: String?) -> Bool {
    guard let repository else { return true }
    return repositoryFilter.isEmpty || repositoryFilter.contains(repository)
  }

  /// Takes back what the filter now hides, and refreshes active PRs right away so the live bar
  /// is current. Every repository is already loaded, so nothing else needs reading.
  private func repositoryFilterChanged() {
    bannerQueue.removeAll { !shows($0.repository) }
    if let event = recentEvent, !shows(event.repository) {
      notificationTask?.cancel()
      recentEvent = nil
      if !bannerQueue.isEmpty { present(bannerQueue.removeFirst()) }
    }
    guard !isDemo else { return }
    let hidden = events.filter { !shows($0.repository) }.map(\.id)
    if !hidden.isEmpty {
      UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: hidden)
    }
    lastActiveRefresh = .distantPast
  }
  /// PR counts per state after the date range, repository filter, and search.
  private(set) var stateCounts: [StateCount] = []
  var activityWindow: ActivityWindow = .day {
    didSet { if activityWindow != oldValue { regroupActivity() } }
  }
  @ObservationIgnored private var activityGroupedAt = Date.distantPast
  var activitySearch = "" {
    didSet { if activitySearch != oldValue { regroupActivity() } }
  }
  var activityQuery: String { activitySearch.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var selectedStates: Set<PRGroup> = []
  /// All is stored as an empty set so there is one unfiltered state.
  var stateFilter: Set<PRGroup> {
    get { selectedStates }
    set {
      let selection = newValue.count == PRGroup.allCases.count ? [] : newValue
      guard selection != selectedStates else { return }
      selectedStates = selection
      regroupActivity()
    }
  }
  var enabledStates: Set<PRGroup> {
    stateFilter.isEmpty ? Set(PRGroup.allCases) : stateFilter
  }
  var activityLayout: ActivityLayout =
    ActivityLayout(rawValue: UserDefaults.standard.string(forKey: "activityLayout") ?? "") ?? .list
  {
    didSet {
      if !isDemo { UserDefaults.standard.set(activityLayout.rawValue, forKey: "activityLayout") }
      // The board counts auto-merge PRs as merging; the list doesn't.
      regroupActivity()
    }
  }
  /// Stacks manually folded in the list or on the board, by the ID of their bottom PR.
  private(set) var foldedStacks: Set<String> = []

  func toggleStack(_ bottom: String) {
    if foldedStacks.remove(bottom) == nil { foldedStacks.insert(bottom) }
  }

  /// Repositories collapsed in the activity list, remembered across launches.
  private(set) var collapsedRepositories: Set<String> =
    Set(UserDefaults.standard.stringArray(forKey: "collapsedRepositories") ?? [])

  /// The island's laid-out size, reported by the view and used for pointer hit-testing.
  @ObservationIgnored var islandSize: CGSize = .zero

  @ObservationIgnored private let githubService = GitHubService()
  let updater = Updater()
  @ObservationIgnored private var loops: [Task<Void, Never>] = []
  @ObservationIgnored private var hoverTask: Task<Void, Never>?
  @ObservationIgnored private var notificationTask: Task<Void, Never>?
  @ObservationIgnored private var liveCycle: Task<Void, Never>?
  @ObservationIgnored private var liveShownFor: TimeInterval = 0
  /// Banners waiting for the one showing to finish, in turn.
  @ObservationIgnored private var bannerQueue: [IslandEvent] = []
  @ObservationIgnored private var lastGitHubRefresh = Date.distantPast
  @ObservationIgnored private var lastActiveRefresh = Date.distantPast
  /// When every search last ran in full; between those, a one-point check finds what changed.
  @ObservationIgnored private var lastFullRefresh = Date.distantPast
  /// GitHub asked us to wait (rate limit); no GitHub refresh until then.
  @ObservationIgnored private var githubPausedUntil: Date?
  /// Little of the hourly budget is left, so refresh slowly until it resets.
  @ObservationIgnored private var githubBudgetLow = false
  /// GitHub's hourly GraphQL budget as of the last answer, for the footer's quota bar.
  private(set) var githubBudget: RateBudget?
  /// The Mac is asleep, its screens are off, or the session is locked: nobody is looking.
  @ObservationIgnored private var away = false
  @ObservationIgnored private var systemObservers: [NSObjectProtocol] = []
  enum ActivityLayout: String {
    case list, board, tree
  }

  /// `idle` blends into the notch; `live` shows work in progress; `banner` announces a change.
  enum Presentation: Equatable {
    case idle, live, banner, expanded
  }

  var isLive: Bool { !merging.isEmpty || !checking.isEmpty }

  /// Notifications not yet dismissed, newest first: each PR once, with its latest change, in
  /// the repositories shown, up to `inboxLimit`.
  var inbox: [IslandEvent] {
    var seen = Set<String>()
    var items: [IslandEvent] = []
    for event in events where items.count < Self.inboxLimit {
      guard settings.announcedKinds.contains(event.kind.rawValue), shows(event.repository),
        seen.insert(event.reference).inserted
      else { continue }
      // A PR's newer change comes back after an older one was dismissed.
      if !dismissed.contains(event.id) { items.append(event) }
    }
    return items
  }

  /// How many notifications the inbox keeps until they're dismissed; the oldest go first.
  static let inboxLimit = 99

  /// Takes a notification out of the inbox for good: dismissed, or opened.
  func dismiss(_ event: IslandEvent) {
    withAnimation(Motion.snappy) { _ = dismissed.insert(event.id) }
    saveDismissed()
  }

  /// Empties the inbox, including what's past its size, so nothing older moves up in its place.
  func dismissAll() {
    let shown = events.filter {
      settings.announcedKinds.contains($0.kind.rawValue) && shows($0.repository)
    }
    withAnimation(Motion.snappy) { dismissed.formUnion(shown.map(\.id)) }
    saveDismissed()
  }

  private func saveDismissed() {
    guard !isDemo else { return }
    // The ledger keeps 500 changes, so older dismissals can go with them.
    let kept = Set(events.map(\.id))
    UserDefaults.standard.set(Array(dismissed.intersection(kept)), forKey: "inboxDismissed")
  }

  /// Shows the checks behind a hovered ring after a short rest, and hides them a moment after
  /// the pointer leaves, so it can move from the ring onto the preview.
  func hoverChecks(_ preview: ChecksPreview, pr: PullRequest, inside: Bool) {
    guard checksPreview?.pinned != true, dropdown == nil else { return }
    checksHoverTask?.cancel()
    guard inside else { return hideChecksSoon() }
    checksHoverTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
      guard let self, expanded else { return }
      showChecks(preview, pr: pr)
    }
  }

  func toggleChecks(_ preview: ChecksPreview, pr: PullRequest) {
    checksHoverTask?.cancel()
    if let current = checksPreview, current.pinned, current.matches(preview) {
      closeChecksPreview()
    } else {
      expanded = true
      dropdown = nil
      var pinned = preview
      pinned.pinned = true
      showChecks(pinned, pr: pr)
    }
  }

  private func showChecks(_ preview: ChecksPreview, pr: PullRequest) {
    withAnimation(Motion.snappy) { checksPreview = preview }
    loadChecks(pr, queue: preview.queue)
  }

  func closeChecksPreview() {
    checksHoverTask?.cancel()
    checksRefresh?.cancel()
    withAnimation(Motion.snappy) { checksPreview = nil }
  }

  /// The pointer on the preview keeps it open.
  func hoverChecksPreview(_ inside: Bool) {
    guard checksPreview?.pinned != true else { return }
    checksHoverTask?.cancel()
    if !inside { hideChecksSoon() }
  }

  private func hideChecksSoon() {
    checksHoverTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(0.25)) } catch { return }
      self?.closeChecksPreview()
    }
  }

  /// Reads the checks unless they were read moments ago, and again every 10 seconds while the
  /// preview is open and some still run.
  private func loadChecks(_ pr: PullRequest, queue: Bool) {
    let key = ChecksPreview.key(pr.id, queue: queue)
    checksRefresh?.cancel()
    checksRefresh = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        if isDemo {
          checkLists[key] = demoDetails(pr.id).map { Check.sorted($0.checks) } ?? []
          return
        }
        // The PR's page read its head checks moments ago: show those instead of reading again.
        if !queue, let details = pullRequestDetails[pr.id],
          Date().timeIntervalSince(details.fetchedAt) <= 10,
          Date().timeIntervalSince(checkListTimes[key] ?? .distantPast) > 10
        {
          withAnimation(Motion.snappy) { checkLists[key] = details.sortedChecks }
          checkListTimes[key] = details.fetchedAt
          checkListErrors.remove(key)
        }
        if Date().timeIntervalSince(checkListTimes[key] ?? .distantPast) > 10 {
          do {
            let checks = try await githubService.checks(of: pr, queue: queue)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.snappy) { checkLists[key] = checks }
            checkListTimes[key] = Date()
            checkListErrors.remove(key)
          } catch {
            guard !Task.isCancelled else { return }
            if checkLists[key] == nil { checkListErrors.insert(key) }
          }
        }
        guard checkLists[key]?.contains(where: { $0.outcome == .running }) == true else { return }
        do { try await Task.sleep(for: .seconds(10)) } catch { return }
      }
    }
  }

  /// Every live PR, merging first; the live bar cycles through them.
  var livePullRequests: [PullRequest] { merging + checking }

  /// The PR the live bar shows now.
  var livePullRequest: PullRequest? {
    let live = livePullRequests
    return live.first { $0.id == liveID } ?? live.first
  }

  /// Where the live bar is in its cycle, from 0.
  var liveIndex: Int {
    livePullRequests.firstIndex { $0.id == livePullRequest?.id } ?? 0
  }

  /// Moves the live bar by `offset` PRs, around the cycle.
  func stepLive(_ offset: Int) { showLive(at: liveIndex + offset) }

  func showLive(at index: Int) {
    let live = livePullRequests
    guard live.count > 1 else { return }
    liveShownFor = 0
    withAnimation(Motion.snappy) {
      liveID = live[(index % live.count + live.count) % live.count].id
    }
  }

  /// With more than one PR live, the bar moves to the next every 5 seconds, holding still while
  /// the pointer is on it.
  private func cycleLive() {
    guard livePullRequests.count > 1 else {
      liveCycle?.cancel()
      liveCycle = nil
      return
    }
    guard liveCycle == nil else { return }
    liveShownFor = 0
    liveCycle = Task { [weak self] in
      while true {
        do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
        guard let self else { return }
        if liveHovered || (checksPreview?.liveBar == true && checksPreview?.pinned == true) {
          continue
        }
        liveShownFor += 0.5
        if liveShownFor >= 5 { stepLive(1) }
      }
    }
  }

  var presentation: Presentation {
    if expanded { return .expanded }
    if recentEvent != nil { return .banner }
    return isLive ? .live : .idle
  }

  init(demo: Bool = false) {
    isDemo = demo
    settings = demo ? AppSettings() : AppSettings.load(from: AppFiles.settings)
    if demo {
      // Previews must not depend on this Mac's remembered choices.
      repositoryFilter = []
      activityLayout = .list
      loadDemo()
      return
    }
    do {
      try AppFiles.prepare()
      if let data = try? Data(contentsOf: AppFiles.snapshot) {
        github = try? JSONDecoder().decode(GitHubSnapshot.self, from: data)
      }
      if let data = try? Data(contentsOf: AppFiles.events) {
        events = (try? JSONDecoder().decode([IslandEvent].self, from: data)) ?? []
      }
    } catch { persistenceError = error.localizedDescription }
    regroup()
  }

  private func setGitHub(_ snapshot: GitHubSnapshot?) {
    github = snapshot
    regroup()
  }

  private func regroup() {
    let all = shownPullRequests()
    let open = all.filter { $0.state == "OPEN" }
    openPRs = open
    let links = PRStacks.links(all)
    if links != stackLinks { stackLinks = links }
    // The live bar follows the repository filter.
    let mine = open.filter {
      $0.author != nil && $0.author == github?.login && shows($0.repository)
    }
    merging = mine.filter(\.isMerging).sorted {
      ($0.queuePosition ?? .max, $1.updatedAt) < ($1.queuePosition ?? .max, $0.updatedAt)
    }
    checking = mine.filter { pr in
      !pr.isMerging && pr.status != .failed
        && ((pr.checkSummary?.pending ?? 0) > 0 || pr.checks == "PENDING")
    }
    .sorted { $0.updatedAt > $1.updatedAt }
    cycleLive()
    var avatars: [String: URL] = [:]
    for pr in all where pr.group != nil {
      if avatars[pr.repository] == nil || pr.ownerAvatar != nil {
        avatars[pr.repository] = pr.ownerAvatar
      }
    }
    // Chosen repositories stay listed even with no PRs right now, so they can be unchosen.
    let names = Set(all.filter { $0.group != nil }.map(\.repository)).union(repositoryFilter)
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    let choices = names.map { (name: $0, avatar: avatars[$0]) }
    if choices.map(\.name) != repositoryChoices.map(\.name)
      || choices.map(\.avatar) != repositoryChoices.map(\.avatar)
    {
      repositoryChoices = choices
    }
    regroupActivity()
  }

  private func regroupActivity(now: Date = Date()) {
    activityGroupedAt = now
    let all = shownPullRequests()
    let scoped = repositoryFilter.isEmpty ? all : all.filter { shows($0.repository) }
    let query = activityQuery
    let numberQuery = query.first == "#" ? String(query.dropFirst()) : query
    let matches =
      query.isEmpty
      ? scoped
      : scoped.filter {
        $0.title.localizedStandardContains(query)
          || $0.repository.localizedStandardContains(query)
          || String($0.number).hasPrefix(numberQuery)
      }
    let fresh = PRGrouping.repositories(
      matches, window: activityWindow, states: stateFilter, now: now)
    if fresh != repositories { repositories = fresh }
    let unfiltered = PRGrouping.sections(
      matches, window: activityWindow, now: now, board: activityLayout == .board)
    let counts = unfiltered.map { StateCount(group: $0.group, count: $0.pullRequests.count) }
    if counts != stateCounts { stateCounts = counts }
    // No columns until GitHub has answered, so the board doesn't show empty ones while loading.
    let board =
      activityLayout == .board
      ? unfiltered : PRGrouping.sections(matches, window: activityWindow, now: now, board: true)
    let columns =
      github == nil ? [] : PRGrouping.boardColumns(board, states: stateFilter)
    if columns != sections { sections = columns }
  }

  func toggleState(_ group: PRGroup) {
    var selection = enabledStates
    if selection.remove(group) == nil { selection.insert(group) }
    stateFilter = selection
  }

  func toggleCollapsed(_ repository: String) {
    if collapsedRepositories.remove(repository) == nil { collapsedRepositories.insert(repository) }
    guard !isDemo else { return }
    UserDefaults.standard.set(collapsedRepositories.sorted(), forKey: "collapsedRepositories")
  }

  var cached: Bool {
    githubError != nil
      || (github.map { Date().timeIntervalSince($0.fetchedAt) > settings.githubRefreshSeconds * 2 }
        ?? false)
  }

  func start() {
    guard !isDemo, loops.isEmpty else { return }
    observeSystem()
    updater.start()
    Task { await loadLoginItem() }
    // One loop for GitHub, so a full refresh and an active one never overlap. Discovery finds
    // new PRs and refreshes quiet ones; in between, active PRs refresh on their own schedule.
    loops.append(
      Task { [weak self] in
        while !Task.isCancelled {
          guard let self else { return }
          let now = Date()
          if expanded && activityWindow != .all && now.timeIntervalSince(activityGroupedAt) >= 60 {
            regroupActivity(now: now)
          }
          if canRefreshGitHub {
            let idle = Self.idleSeconds >= 300
            // With nobody at the Mac, new PRs are looked for every 3 minutes instead of every
            // minute; the next keypress or mouse move catches up at once.
            let discovery =
              githubBudgetLow
              ? max(settings.githubRefreshSeconds, 300)
              : idle ? max(settings.githubRefreshSeconds, 180) : settings.githubRefreshSeconds
            // With nobody at the Mac, active PRs refresh once a minute; banners still land
            // within a minute, and the next keypress or mouse move brings the pace back.
            let active =
              idle ? max(settings.activeRefreshSeconds, 60) : settings.activeRefreshSeconds
            if now.timeIntervalSince(lastGitHubRefresh) >= discovery {
              await discover()
            } else if !githubBudgetLow, now.timeIntervalSince(lastActiveRefresh) >= active {
              await refreshActive()
            }
          }
          do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
      })
  }

  /// Seconds since the last keyboard, mouse, or trackpad input.
  private static var idleSeconds: TimeInterval {
    // ~0 is kCGAnyInputEventType: any kind of input.
    guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
  }

  private var canRefreshGitHub: Bool {
    !away && (githubPausedUntil.map { Date() >= $0 } ?? true)
  }

  /// Pauses GitHub refreshes while nobody is looking, and catches up right after.
  private func observeSystem() {
    let center = NSWorkspace.shared.notificationCenter
    let pause: [Notification.Name] = [
      NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
      NSWorkspace.sessionDidResignActiveNotification,
    ]
    let resume: [Notification.Name] = [
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ]
    for name in pause {
      systemObservers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in self?.away = true }
        })
    }
    for name in resume {
      systemObservers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in
            guard let self, self.away else { return }
            self.away = false
            self.lastGitHubRefresh = .distantPast
          }
        })
    }
  }

  /// Slows down when GitHub's budget runs low, and waits when GitHub says to.
  private func pace(after error: Error? = nil) async {
    if let budget = await githubService.budget {
      if githubBudget != budget { githubBudget = budget }
      githubBudgetLow = budget.remaining < 300
      if budget.remaining == 0 { githubPausedUntil = budget.resetAt }
    }
    guard let error, error.localizedDescription.localizedCaseInsensitiveContains("rate limit")
    else { return }
    // A secondary limit asks for a short wait; the hourly one lasts until its reset.
    let reset = await githubService.budget?.resetAt
    githubPausedUntil = max(Date().addingTimeInterval(120), reset ?? .distantPast)
  }

  func stop() {
    for loop in loops { loop.cancel() }
    loops = []
    updater.stop()
    for observer in systemObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    systemObservers = []
    hoverTask?.cancel()
    notificationTask?.cancel()
    liveCycle?.cancel()
    liveCycle = nil
  }

  /// Every 10 minutes, and whenever there's nothing to compare against, every search runs in
  /// full. In between, a one-point check of the searches names the PRs that changed, and only
  /// those are read: most minutes cost one point instead of six to eight.
  private func discover() async {
    guard let current = github, current.searchFingerprint != nil,
      Date().timeIntervalSince(lastFullRefresh) < 600,
      (try? RepositorySelection(text: settings.repositories).fingerprint) == current.selection,
      await refreshChanged(current)
    else { return await refreshGitHub() }
  }

  /// When PRs at the steady pace were last read.
  @ObservationIgnored private var lastSteadyRefresh = Date.distantPast

  /// An active refresh is reading. It doesn't show as refreshing, so it has its own flag; the
  /// other reads wait for it, so an older answer never lands over a newer one.
  @ObservationIgnored private var activeRefreshing = false

  /// Waits out an active refresh in flight, a second or so at most.
  private func afterActiveRefresh() async {
    while activeRefreshing { try? await Task.sleep(for: .milliseconds(100)) }
  }

  func refreshGitHub() async {
    guard !githubRefreshing, !isDemo else { return }
    githubRefreshing = true
    await afterActiveRefresh()
    defer {
      githubRefreshing = false
      lastGitHubRefresh = Date()
    }
    do {
      let selection = try RepositorySelection(text: settings.repositories)
      let fresh = try await githubService.fetch(selection: selection, previous: github)
      await pace()
      guard
        (try? RepositorySelection(text: settings.repositories).fingerprint) == selection.fingerprint
      else { return }
      try apply(fresh)
      lastFullRefresh = Date()
      githubError = nil
    } catch {
      githubError = error.localizedDescription
      await pace(after: error)
    }
  }

  private struct PRPageSource {
    var cursor: String
    var openSearch: String?
  }

  func canLoadMorePRs(in group: PRGroup? = nil) -> Bool {
    guard let github else { return false }
    return nextPRPage(in: group, snapshot: github) != nil
  }

  private func nextPRPage(in group: PRGroup?, snapshot: GitHubSnapshot) -> PRPageSource? {
    let groups = group.map { Set([$0]) } ?? stateFilter
    if groups.isEmpty || groups.contains(where: { $0 != .merged }),
      let searches = snapshot.openSearchProgress,
      let name = searches.keys.filter({ searches[$0]?.nextCursor != nil }).min(by: {
        (searches[$0]?.pages ?? 0, $0) < (searches[$1]?.pages ?? 0, $1)
      }), let cursor = searches[name]?.nextCursor
    {
      return PRPageSource(cursor: cursor, openSearch: name)
    }
    if groups.isEmpty || groups.contains(.merged), let cursor = snapshot.mergedHistory?.nextCursor {
      return PRPageSource(cursor: cursor)
    }
    return nil
  }

  /// Example data only: "Load more PRs" as it is after GitHub's servers failed, for captures.
  func previewServerError() {
    morePRsError = GitHubService.serverErrorMessage
  }

  func loadMorePRs(in group: PRGroup? = nil) async {
    guard !githubRefreshing, var snapshot = github,
      let source = nextPRPage(in: group, snapshot: snapshot)
    else { return }
    loadingMorePRs = true
    githubRefreshing = true
    morePRsError = nil
    defer {
      loadingMorePRs = false
      githubRefreshing = false
    }
    await afterActiveRefresh()
    if isDemo {
      if var example = snapshot.pullRequests.first(where: { $0.state == "MERGED" }) {
        example.id = "demo-older-merge"
        example.number = 399
        example.title = "Archive the release dashboard"
        example.mergedAt = Date().addingTimeInterval(-40 * 86_400)
        snapshot.pullRequests.append(example)
      }
      snapshot.mergedHistory = MergedHistory(nextCursor: nil)
      setGitHub(snapshot)
      return
    }
    do {
      let selection = try RepositorySelection(text: settings.repositories)
      guard selection.fingerprint == snapshot.selection else { return }
      let page = try await githubService.morePullRequests(
        after: source.cursor, login: snapshot.login, selection: selection,
        openSearch: source.openSearch)
      await pace()
      guard var latest = github, latest.login == snapshot.login,
        latest.selection == snapshot.selection,
        (try? RepositorySelection(text: settings.repositories).fingerprint) == latest.selection
      else { return }
      if let name = source.openSearch {
        guard var searches = latest.openSearchProgress, let progress = searches[name],
          progress.nextCursor == source.cursor
        else { return }
        searches[name] = OpenSearchProgress(nextCursor: page.nextCursor, pages: progress.pages + 1)
        latest.openSearchProgress = searches
        latest.isLimited = searches.values.contains { $0.nextCursor != nil }
      } else {
        guard latest.mergedHistory?.nextCursor == source.cursor else { return }
        latest.mergedHistory = MergedHistory(nextCursor: page.nextCursor)
        latest.mergedLimited = page.nextCursor != nil
      }
      var known = Dictionary(
        latest.pullRequests.enumerated().map { ($0.element.id, $0.offset) },
        uniquingKeysWith: { first, _ in first })
      for pr in page.pullRequests {
        if let index = known[pr.id] {
          if pr.reviewRequested { latest.pullRequests[index].reviewRequested = true }
        } else {
          known[pr.id] = latest.pullRequests.count
          latest.pullRequests.append(pr)
        }
      }
      let paged = MergeTiming.stamped(latest, previous: github)
      try JSONEncoder().encode(paged).write(to: AppFiles.snapshot, options: .atomic)
      // Paging should not produce live announcements or mark the snapshot refreshed.
      setGitHub(paged)
    } catch {
      morePRsError = error.localizedDescription
      await pace(after: error)
    }
  }

  /// Reads only the PRs the one-point check says changed. False when the check can't stand in
  /// for a full refresh: a search found too many PRs, or the account changed.
  private func refreshChanged(_ current: GitHubSnapshot) async -> Bool {
    guard !githubRefreshing, !isDemo, let baseline = current.searchFingerprint else {
      return true
    }
    githubRefreshing = true
    defer { githubRefreshing = false }
    await afterActiveRefresh()
    do {
      let selection = try RepositorySelection(text: settings.repositories)
      guard
        let (login, fingerprint) = try await githubService.searchFingerprint(selection: selection),
        login == current.login
      else { return false }
      let changed = fingerprint.changedIDs(since: baseline)
      let updated =
        changed.isEmpty ? [] : try await githubService.pullRequests(ids: changed, login: login)
      await pace()
      lastGitHubRefresh = Date()
      // A full refresh may have landed meanwhile; merge into the latest snapshot.
      guard let latest = github, latest.login == login, latest.selection == selection.fingerprint
      else { return true }
      var byID = Dictionary(latest.pullRequests.map { ($0.id, $0) }) { first, _ in first }
      for var pr in updated {
        // A PR past the head of every search isn't in the fingerprint: keep what's known.
        pr.reviewRequested =
          fingerprint.entries[pr.id] == nil
          ? byID[pr.id]?.reviewRequested ?? false : fingerprint.found(pr.id, by: "reviews")
        byID[pr.id] = pr
      }
      // GitHub no longer has a PR that left every search and can't be read: it was deleted, or
      // access to it was lost. Kept, it would show as open and still lead its repository.
      let read = Set(updated.map(\.id))
      for id in changed where !read.contains(id) && fingerprint.entries[id] == nil {
        byID[id] = nil
      }
      var next = latest
      next.fetchedAt = Date()
      next.searchFingerprint = fingerprint
      if updated.isEmpty && changed.isEmpty {
        // Nothing changed: no events to find and nothing new to save. The time it was checked
        // shows from memory; the saved copy catches up with the next change.
        setGitHub(next)
      } else {
        next.pullRequests = byID.values.sorted { $0.updatedAt > $1.updatedAt }
        try apply(next)
      }
      githubError = nil
    } catch {
      lastGitHubRefresh = Date()
      githubError = error.localizedDescription
      await pace(after: error)
    }
    return true
  }

  /// Refreshes the active PRs by ID, between full refreshes. Quiet when nothing changed.
  func refreshActive() async {
    guard !githubRefreshing, !activeRefreshing, !isDemo, githubError == nil, let current = github
    else { return }
    // Checks running or merging: every time. Recently edited, or set to merge once allowed:
    // every 30 seconds or so; those rarely change faster than that.
    let now = Date()
    let steadyDue =
      now.timeIntervalSince(lastSteadyRefresh) >= max(settings.activeRefreshSeconds * 3, 30)
    let ids = current.pullRequests.filter {
      switch $0.refreshPace(at: now) {
      case .fast: true
      case .steady: steadyDue
      case nil: false
      }
    }.map(\.id)
    lastActiveRefresh = now
    if steadyDue { lastSteadyRefresh = now }
    guard !ids.isEmpty else { return }
    activeRefreshing = true
    defer { activeRefreshing = false }
    do {
      let updated = try await githubService.pullRequests(ids: ids, login: current.login)
      await pace()
      // A full refresh may have landed meanwhile; merge into the latest snapshot.
      guard let latest = github, latest.login == current.login,
        latest.selection == current.selection
      else { return }
      var byID = Dictionary(latest.pullRequests.map { ($0.id, $0) }) { first, _ in first }
      var changed = false
      // An active PR GitHub can no longer read was deleted, or access to it was lost.
      let read = Set(updated.map(\.id))
      for id in ids where !read.contains(id) && byID[id] != nil {
        byID[id] = nil
        changed = true
      }
      for var pr in updated {
        // Review requests come from search; keep what the last full refresh found.
        pr.reviewRequested = byID[pr.id]?.reviewRequested ?? false
        if byID[pr.id] != pr {
          byID[pr.id] = pr
          changed = true
        }
      }
      guard changed else { return }
      var next = latest
      next.pullRequests = byID.values.sorted { $0.updatedAt > $1.updatedAt }
      try apply(next)
    } catch { await pace(after: error) }
  }

  /// Records a new snapshot: finds what changed, saves, and announces it.
  private func apply(_ fetched: GitHubSnapshot) throws {
    let fresh = MergeTiming.stamped(fetched, previous: github)
    let known = Set(events.map(\.id))
    let changes = GitHubChanges.events(previous: github, current: fresh).filter {
      !known.contains($0.id)
    }
    // Enough for a busy day of changes, so the inbox's 24 hours are always there.
    let newEvents = Array((changes + events).prefix(500))
    // Persist the notification ledger before emitting side effects; a restart never replays it.
    try JSONEncoder().encode(newEvents).write(to: AppFiles.events, options: .atomic)
    try JSONEncoder().encode(fresh).write(to: AppFiles.snapshot, options: .atomic)
    events = newEvents
    setGitHub(fresh)
    let announced = changes.filter {
      settings.announcedKinds.contains($0.kind.rawValue) && shows($0.repository)
    }
    guard !announced.isEmpty else { return }
    Task { await announce(announced) }
  }

  /// Names the checks behind a failure before announcing it, for about a point per PR, so
  /// the banner reads "Checks failed: unit" rather than just "Checks failed".
  private func announce(_ changes: [IslandEvent]) async {
    var announced = changes
    for index in announced.indices.filter({ announced[$0].kind == .failed }).prefix(3) {
      guard
        let pr = github?.pullRequests.first(where: { $0.url == announced[index].url }),
        let details = try? await githubService.details(of: pr)
      else { continue }
      pullRequestDetails[pr.id] = details
      announced[index].note = details.failureNote
    }
    if settings.bannersEnabled {
      for event in announced.sorted(by: { $0.kind.bannerPriority < $1.kind.bannerPriority }) {
        showEvent(event)
      }
    }
    for event in announced { notify(event) }
  }

  /// Applies and saves settings edited in the island. Only changes to what is fetched start a
  /// refetch; display preferences apply as they are.
  func applySettings(_ proposed: AppSettings) {
    do {
      _ = try RepositorySelection(text: proposed.repositories)
      let previous = settings
      settings = proposed
      saveSettings()
      if proposed.repositories != previous.repositories {
        lastGitHubRefresh = .distantPast
      }
      NotificationCenter.default.post(name: .islandSettingsChanged, object: nil)
    } catch { persistenceError = error.localizedDescription }
  }

  /// Applies a display preference and saves it without refetching.
  func update(_ change: (inout AppSettings) -> Void) {
    change(&settings)
    guard !isDemo else { return }
    do { try settings.save(to: AppFiles.settings) } catch {
      persistenceError = error.localizedDescription
    }
  }

  func saveSettings() {
    guard !isDemo else { return }
    do {
      _ = try RepositorySelection(text: settings.repositories)
      try settings.save(to: AppFiles.settings)
      persistenceError = nil
    } catch { persistenceError = error.localizedDescription }
  }

  func setHovered(_ inside: Bool) {
    hovered = inside
    if touring { return }
    hoverTask?.cancel()
    // The live bar and a banner stay on top when the island opens, so they can still be clicked
    // and opening needs no longer hover. Leaving waits a moment, so overshooting the edge
    // doesn't close it.
    let delay = inside ? settings.hoverDelay : settings.closeDelay
    hoverTask = Task { [weak self] in
      guard let self else { return }
      do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      // A menu opened from the island draws outside it, so leaving for the menu keeps it open.
      // Setup opens the island by itself, so it stays until finished or skipped.
      if !Task.isCancelled, inside || (!menuOpen && !showingTour) { expanded = inside }
    }
  }

  func startOnboarding() {
    hoverTask?.cancel()
    showingSettings = false
    onboardingStep = .welcome
    showingOnboarding = true
    expanded = true
  }

  /// Opens "What's new" when this version has notes not yet shown. `force` shows the running
  /// version's notes anyway, for captures.
  func startWhatsNewIfUnseen(force: Bool = false) {
    let tour =
      force
      ? WhatsNewTour.all()
      : WhatsNewTour(lastSeen: settings.lastSeenVersion)
    guard let tour else {
      // Nothing to show still marks this version seen, so a later one only shows its own.
      if settings.lastSeenVersion != WhatsNewTour.currentVersion, !force {
        update { $0.lastSeenVersion = WhatsNewTour.currentVersion }
      }
      return
    }
    hoverTask?.cancel()
    showingSettings = false
    whatsNew = tour
    expanded = true
    // Seen once it opens, so quitting halfway doesn't bring it back on the next launch.
    if !force { update { $0.lastSeenVersion = WhatsNewTour.currentVersion } }
  }

  /// Done and Skip both mark this version's notes seen.
  func finishWhatsNew() {
    withAnimation(Motion.snappy) { whatsNew = nil }
    update { $0.lastSeenVersion = WhatsNewTour.currentVersion }
  }

  /// Finishing and skipping both end setup for good; Settings can run it again.
  func finishOnboarding() {
    // Someone just set up has nothing new to catch up on.
    update {
      $0.onboardingCompleted = true
      $0.lastSeenVersion = WhatsNewTour.currentVersion
    }
    showingOnboarding = false
    githubConnection = nil
  }

  func checkGitHubConnection() async {
    let connection = await GitHubConnection.check()
    let wasConnected = githubConnection.map { if case .connected = $0 { true } else { false } }
    githubConnection = connection
    // The first time setup sees an account, load its pull requests behind it.
    if case .connected = connection, wasConnected != true { await refreshGitHub() }
  }

  func openSettings() {
    hoverTask?.cancel()
    showingSettings = true
    expanded = true
  }

  func dismiss() {
    hoverTask?.cancel()
    expanded = false
  }

  /// Shows a banner for 5 seconds; on the closed island, longer while the pointer rests on it.
  /// Banners arriving meanwhile wait their turn, each with its full time; one about the same PR
  /// replaces the waiting one. The open island shows them in its activity row.
  func showEvent(_ event: IslandEvent) {
    guard shows(event.repository) else { return }
    guard recentEvent != nil else { return present(event) }
    if let index = bannerQueue.firstIndex(where: { $0.reference == event.reference }) {
      bannerQueue[index] = event
    } else {
      bannerQueue.append(event)
    }
  }

  private func present(_ event: IslandEvent) {
    recentEvent = event
    bannerShownAt = Date()
    notificationTask?.cancel()
    notificationTask = Task { [weak self] in
      do {
        try await Task.sleep(for: .seconds(Self.bannerSeconds))
        // The open island is always under the pointer, so there a banner keeps to its time.
        while self?.hovered == true, self?.expanded == false {
          try await Task.sleep(for: .seconds(0.5))
        }
      } catch { return }
      guard let self else { return }
      if bannerQueue.isEmpty {
        recentEvent = nil
      } else {
        withAnimation(Motion.morph) { present(bannerQueue.removeFirst()) }
      }
    }
  }

  /// Every kind of announcement, in the order the showcase plays them.
  static let announcementKinds: [PRStatus] = [
    .opened, .draft, .readyForReview, .ready, .previewReady, .queued, .merged, .mergeFailed,
    .failed, .review,
  ]

  /// Example data only: an announcement of this kind about a fitting example PR.
  private func demoEvent(_ kind: PRStatus) -> IslandEvent? {
    let examples: [PRStatus: String] = [
      .opened: "demo4", .draft: "demo5", .readyForReview: "demo4", .ready: "demo4",
      .previewReady: "demo4",
      .queued: "demo3", .merged: "demo6", .mergeFailed: "demo3", .failed: "demo2",
      .review: "demo1",
    ]
    guard let id = examples[kind], let pr = github?.pullRequests.first(where: { $0.id == id })
    else { return nil }
    var event = IslandEvent(
      id: "showcase-\(kind.rawValue)", title: "\(pr.repository) #\(pr.number) · \(kind.label)",
      detail: pr.title, url: pr.url, occurredAt: Date(), kind: kind, repository: pr.repository)
    if kind == .failed { event.note = demoDetails(id)?.failureNote }
    if kind == .previewReady, let preview = pr.readyPreviews.first, let url = preview.url {
      event.url = url
      event.note = pr.readyPreviews.map(\.name).joined(separator: ", ")
    }
    return event
  }

  /// Example data only: shows one announcement's banner, to preview it.
  func previewEvent(_ kind: PRStatus) {
    guard isDemo, let event = demoEvent(kind) else { return }
    showEvent(event)
  }

  /// Example data only: one PR's life for the website's captures (`--story <kind>`). #433 is in
  /// the state the announcement is about, and nothing else is live, so the live bar shows only
  /// while #433 is merging.
  func previewStory(_ kind: PRStatus) {
    guard isDemo, var snapshot = github,
      let index = snapshot.pullRequests.firstIndex(where: { $0.id == "demo3" })
    else { return }
    for other in snapshot.pullRequests.indices where other != index {
      snapshot.pullRequests[other].checks = "SUCCESS"
      snapshot.pullRequests[other].checkSummary = CheckSummary(passed: 5, failed: 0, pending: 0)
      snapshot.pullRequests[other].autoMerge = false
      snapshot.pullRequests[other].queuePosition = nil
    }
    var pr = snapshot.pullRequests[index]
    if kind != .queued {
      pr.autoMerge = false
      pr.queuePosition = nil
      pr.mergingSince = nil
      pr.checks = "SUCCESS"
      pr.checkSummary = CheckSummary(passed: 5, failed: 0, pending: 0)
    }
    switch kind {
    case .draft: pr.isDraft = true
    case .failed:
      pr.checks = "FAILURE"
      pr.checkSummary = CheckSummary(passed: 4, failed: 1, pending: 0)
    case .ready: pr.mergeStateStatus = "CLEAN"
    case .mergeFailed: pr.mergeStateStatus = "BLOCKED"
    case .merged:
      pr.state = "MERGED"
      pr.mergedAt = Date()
    default: break
    }
    snapshot.pullRequests[index] = pr
    setGitHub(snapshot)
    showEvent(
      IslandEvent(
        id: "story-\(kind.rawValue)", title: "\(pr.repository) #\(pr.number) · \(kind.label)",
        detail: pr.title, url: pr.url, occurredAt: Date(), kind: kind, repository: pr.repository))
  }

  /// Example data only: plays each kind of announcement in turn, to preview the banners.
  func runShowcase() {
    guard isDemo else { return }
    let sequence = Self.announcementKinds.compactMap(demoEvent)
    loops.append(
      Task { [weak self] in
        while !Task.isCancelled {
          for item in sequence {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.showEvent(item)
            // Each banner holds for 5 seconds; wait for it to collapse before the next.
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
          }
        }
      })
  }

  /// Example data only: drives the island through every state with its real animations,
  /// for recording a product video. Runs once, about 24 seconds.
  func runTour() {
    guard isDemo else { return }
    let prs = github?.pullRequests ?? []
    func event(_ kind: PRStatus, _ id: String) -> IslandEvent? {
      guard let pr = prs.first(where: { $0.id == id }) else { return nil }
      return IslandEvent(
        id: "tour-\(kind.rawValue)", title: "\(pr.repository) #\(pr.number) · \(kind.label)",
        detail: pr.title, url: pr.url, occurredAt: Date(), kind: kind, repository: pr.repository)
    }
    let merged = event(.merged, "demo6")
    let failed = event(.failed, "demo2")
    touring = true
    loops.append(
      Task { [weak self] in
        @MainActor func step(_ seconds: Double, _ change: () -> Void) async throws {
          try await Task.sleep(for: .seconds(seconds))
          withAnimation(Motion.morph, change)
        }
        do {
          // Live pill, then a merge banner that grows out of it.
          if let merged { try await step(3.0) { self?.showEvent(merged) } }
          try await step(3.2) { self?.recentEvent = nil }
          // Open the list, run a search, then switch to the board.
          try await step(1.4) {
            self?.activityLayout = .list
            self?.expanded = true
          }
          try await step(2.6) { self?.activitySearch = "cache" }
          try await step(1.8) { self?.activitySearch = "" }
          try await step(1.4) { self?.activityLayout = .board }
          try await step(2.8) { self?.expanded = false }
          if let failed { try await step(1.6) { self?.showEvent(failed) } }
          try await step(3.2) { self?.recentEvent = nil }
        } catch {}
        self?.touring = false
      })
  }

  /// Example data only: the tour of a PR's page (`--tour pages`), for recording a product
  /// video. A preview lands, a PR opens with its diff side by side, a stack fans out on the
  /// board, and a merge fails. Runs once, about 30 seconds.
  func runPagesTour() {
    guard isDemo else { return }
    let preview = demoEvent(.previewReady)
    let stacked = github?.pullRequests.first { $0.id == "demo2" }
    // The tour shows the diff side by side; the layout is the viewer's own setting.
    let defaults = UserDefaults.standard
    let layout = defaults.string(forKey: "diffLayout")
    defaults.set("unified", forKey: "diffLayout")
    touring = true
    loops.append(
      Task { [weak self] in
        @MainActor func step(_ seconds: Double, _ change: () -> Void) async throws {
          try await Task.sleep(for: .seconds(seconds))
          withAnimation(Motion.morph, change)
        }
        do {
          // The live bar with the merge queue's checks, then a preview landing.
          if let preview { try await step(2.0) { self?.showEvent(preview) } }
          try await step(3.6) { self?.recentEvent = nil }
          // Open the list, then a PR's page, a file, and the diff side by side.
          try await step(1.2) {
            self?.activityLayout = .list
            self?.expanded = true
          }
          if let stacked { try await step(1.8) { self?.openDetails(stacked) } }
          try await step(3.4) { self?.openFile("Sources/Core/Cache.swift") }
          try await step(2.2) { defaults.set("split", forKey: "diffLayout") }
          try await step(2.6) { self?.closeFile() }
          try await step(1.2) { self?.closeDetails() }
          // Switch to the board, then fold and reopen the stack of #431 and #436.
          try await step(1.2) { self?.activityLayout = .board }
          try await step(1.8) { self?.toggleStack("demo4") }
          try await step(2.4) { self?.toggleStack("demo4") }
          try await step(1.6) { self?.expanded = false }
          // #433 leaves the merge queue without merging.
          try await step(1.6) { self?.previewStory(.mergeFailed) }
          try await step(4.4) { self?.recentEvent = nil }
        } catch {}
        defaults.set(layout, forKey: "diffLayout")
        self?.touring = false
      })
  }

  /// Example data only: the tour of what happens in the island (`--tour activity`), for
  /// recording a product video. Two changes arrive together and take turns on the closed
  /// island; it opens on the inbox; a failure lands in the activity row; the merge queue's
  /// checks preview from the live bar; the inbox is dismissed and cleared. About 31 seconds.
  func runActivityTour() {
    guard isDemo else { return }
    func arrive(_ kind: PRStatus) {
      guard var event = demoEvent(kind) else { return }
      event.id = "tour-\(kind.rawValue)"
      event.occurredAt = Date()
      events.insert(event, at: 0)
      showEvent(event)
    }
    touring = true
    loops.append(
      Task { [weak self] in
        @MainActor func step(_ seconds: Double, _ change: () -> Void) async throws {
          try await Task.sleep(for: .seconds(seconds))
          withAnimation(Motion.morph, change)
        }
        do {
          // The live bar cycles; a preview and a merge arrive at once and take turns.
          try await step(2.5) {
            arrive(.previewReady)
            arrive(.merged)
          }
          // Open on the inbox, then a failure lands in the activity row.
          try await step(10.5) {
            self?.activityLayout = .list
            self?.expanded = true
          }
          try await step(2.0) { arrive(.failed) }
          // The merge queue's checks, from the live bar's ring: #433 first comes round.
          try await step(5.0) { self?.showLive(at: 0) }
          try await step(0.6) { self?.pendingChecks = ChecksPreview.key("demo3", queue: true) }
          try await step(4.0) { self?.closeChecksPreview() }
          // Dismiss one, then clear the rest.
          try await step(0.8) {
            if let front = self?.inbox.first { self?.dismiss(front) }
          }
          try await step(1.2) { self?.tourClearAll = true }
          try await step(1.4) {
            self?.dismissAll()
            self?.tourClearAll = false
          }
          try await step(1.6) { self?.expanded = false }
        } catch {}
        self?.touring = false
      })
  }

  /// macOS turned system notifications down: refused when asked, or they're off for GitIsle
  /// in System Settings, where macOS no longer asks.
  private(set) var notificationsBlocked = false

  /// Turns system notifications on. The toggle answers at once; macOS may still ask for
  /// permission, and turning it down turns them back off.
  func requestNotifications() async {
    settings.notificationsEnabled = true
    notificationsBlocked = false
    let granted =
      (try? await UNUserNotificationCenter.current()
        .requestAuthorization(options: [.alert, .sound])) ?? false
    settings.notificationsEnabled = granted
    notificationsBlocked = !granted
    saveSettings()
  }

  /// Whether GitIsle opens at login, as macOS last reported it.
  private(set) var startsAtLogin = false
  /// Why macOS refused the last change to opening at login.
  private(set) var loginItemError: String?

  func loadLoginItem() async {
    startsAtLogin = await LoginItem.isEnabled()
  }

  /// The toggle answers at once; macOS records the change in the background, and a refusal
  /// puts the toggle back to what macOS reports.
  func setStartsAtLogin(_ enabled: Bool) {
    startsAtLogin = enabled
    loginItemError = nil
    Task {
      do {
        try await LoginItem.set(enabled)
      } catch {
        loginItemError = error.localizedDescription
        startsAtLogin = await LoginItem.isEnabled()
      }
    }
  }

  private func notify(_ event: IslandEvent) {
    guard settings.notificationsEnabled, shows(event.repository) else { return }
    let content = UNMutableNotificationContent()
    if event.kind == .failed, let note = event.note {
      content.title = "\(event.title): \(note)"
      content.body = event.detail
    } else {
      content.title = event.title
      content.body = event.note.map { "\($0) · \(event.detail)" } ?? event.detail
    }
    content.userInfo = ["url": event.url.absoluteString]
    if settings.notificationSound { content.sound = .default }
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: event.id, content: content, trigger: nil))
  }

  /// Example data only: a repository's merged PRs for the share picker, the example ones
  /// first, then a run of older ones.
  private func demoMergedPullRequests(in repository: String, since: Date)
    -> (pullRequests: [PullRequest], files: [String: [String]])
  {
    let titles = [
      "Fade the banner in on wake", "Keep the board's columns level", "Retry a lost refresh",
      "Read the merge queue's checks", "Trim the settings window", "Count checks by state",
      "Draw stacks as one card", "Pace refreshes by the budget", "Name the release notes",
      "Open a file to its diff", "Remember the folded folders", "Share a PR as a card",
    ]
    let base = github?.pullRequests.first { $0.repository == repository }
    var pulls =
      github?.pullRequests.filter {
        $0.repository == repository && $0.mergedAt.map { $0 >= since } == true
      } ?? []
    for (index, title) in titles.enumerated() {
      let merged = Date().addingTimeInterval(-Double(index + 1) * 86_400 * 2.3)
      guard merged >= since, var pr = base else { continue }
      pr.id = "demo-merged-\(index)"
      pr.number = 420 - index * 3
      pr.title = title
      pr.state = "MERGED"
      pr.isDraft = false
      pr.mergedAt = merged
      pr.updatedAt = merged
      pr.createdAt = merged.addingTimeInterval(-86_400)
      pr.additions = [342, 58, 1_204, 17, 96, 410, 233, 12, 75, 640, 88, 501][index]
      pr.deletions = [61, 12, 380, 4, 40, 98, 51, 3, 22, 117, 9, 76][index]
      pr.changedFiles = 3 + index % 7
      pulls.append(pr)
    }
    let files = Dictionary(
      uniqueKeysWithValues: pulls.enumerated().map { index, pr in
        (pr.id, (0..<(pr.changedFiles ?? 4)).map { "Sources/File\((index + $0) % 14).swift" })
      })
    return (pulls.sorted { ($0.mergedAt ?? $0.updatedAt) > ($1.mergedAt ?? $1.updatedAt) }, files)
  }

  /// Example data only: a page for each example PR.
  private func demoDetails(_ id: String) -> PullRequestDetails? {
    guard let pr = github?.pullRequests.first(where: { $0.id == id }) else { return nil }
    let now = Date()
    let started = now.addingTimeInterval(-420)
    func check(
      _ name: String, _ outcome: Check.Outcome, seconds: TimeInterval = 180,
      errors: [Check.Annotation] = []
    ) -> Check {
      Check(
        name: name, workflow: "CI", outcome: outcome, startedAt: started,
        completedAt: outcome == .running ? nil : started.addingTimeInterval(seconds),
        url: pr.url, runID: 1, jobID: 1, errors: errors)
    }
    var checks = [
      check("lint", .passed, seconds: 41), check("build", .passed, seconds: 212),
      check("typecheck", .passed, seconds: 74),
    ]
    switch id {
    case "demo2":
      checks.insert(
        check(
          "unit", .failed, seconds: 301,
          errors: [
            .init(
              path: "Sources/Shortcuts/KeyMap.swift", line: 48,
              message: "XCTAssertEqual failed: (\"⌘K\") is not equal to (\"⌘⇧K\")"),
            .init(
              path: "Sources/Shortcuts/Recorder.swift", line: 112,
              message: "Fatal error: Unexpectedly found nil while unwrapping an Optional value"),
          ]), at: 0)
      checks.append(check("CI Success", .failed, seconds: 3))
    case "demo3", "demo4":
      checks += [check("unit", .running), check("e2e", .running)]
    default:
      checks += [check("unit", .passed, seconds: 287), check("e2e", .passed, seconds: 344)]
    }
    return PullRequestDetails(
      id: id, author: pr.author, baseRefName: pr.baseRefName ?? "main",
      headRefName: pr.headRefName ?? "maya/\(pr.number)",
      createdAt: now.addingTimeInterval(-26 * 3600), additions: 342, deletions: 61,
      changedFiles: 9,
      files: [
        .init(path: "Sources/Core/Cache.swift", additions: 188, deletions: 12),
        .init(path: "Sources/Core/Loader.swift", additions: 74, deletions: 31),
        .init(path: "Sources/Core/Retry.swift", additions: 61, deletions: 0, kind: .added),
        .init(path: "Tests/CoreTests/CacheTests.swift", additions: 48, deletions: 0, kind: .added),
        .init(path: "Sources/App/Launch.swift", additions: 12, deletions: 9),
        .init(path: "Sources/Core/LegacyCache.swift", additions: 0, deletions: 48, kind: .removed),
        .init(path: "Sources/App/Settings.swift", additions: 9, deletions: 2),
        .init(path: "Sources/App/Strings.swift", additions: 4, deletions: 1),
        .init(path: "README.md", additions: 7, deletions: 9),
      ],
      commitCount: 6,
      requestedReviewers: (id == "demo4" ? ["sam", "core"] : ["sam"]).map { .init(name: $0) },
      reviews: [
        .init(author: "lena", state: "APPROVED", submittedAt: now.addingTimeInterval(-5400))
      ],
      commentCount: 4,
      comments: [
        .init(
          author: "lena",
          body:
            "The shortcut map clashes with ⌘K in the search field. Can we scope it to the board?",
          createdAt: now.addingTimeInterval(-9000), verdict: "CHANGES_REQUESTED"),
        .init(
          author: id == "demo2" ? "maya" : "sam",
          body:
            "Good catch, scoped it to the board view and added a test for the search field.\n\nThe test types ⌘K in the search field and checks the board keeps its own shortcut, so a later change can't bring the clash back without failing CI. I also moved the shortcut table into one place, so the board and the search field read from the same list.",
          createdAt: now.addingTimeInterval(-7200),
          reactions: [.init(emoji: "👍", count: 3)]),
        .init(
          author: "lena", body: "", createdAt: now.addingTimeInterval(-5400), verdict: "APPROVED"),
        .init(
          author: "orbit-bot", body: "🚀 Preview deployed to web-431.orbit.dev",
          createdAt: now.addingTimeInterval(-720),
          reactions: [.init(emoji: "🎉", count: 2), .init(emoji: "👀", count: 1)]),
      ],
      checks: checks, previews: pr.previews ?? [],
      actionState: PRActionState(
        isOpen: pr.state == "OPEN", isDraft: pr.isDraft, headOID: pr.headOID, canUpdate: true,
        canPush: true, canEnableAutoMerge: !pr.autoMerge, canDisableAutoMerge: pr.autoMerge,
        autoMergeOn: pr.autoMerge, inQueue: pr.queuePosition != nil,
        queueEnabled: pr.queuePosition != nil,
        mergeStateStatus: pr.checks == "SUCCESS" ? "CLEAN" : "BLOCKED", mergeMethod: "SQUASH",
        isMerged: pr.state == "MERGED", canClose: true),
      fetchedAt: now)
  }

  /// Example data only: the diff every example file shows.
  static let demoPatch = """
    @@ -52,9 +52,21 @@ func loadWorkspace(_ id: Workspace.ID) async throws -> Workspace {
       let cache = try await Cache.shared()
    -  return try await loader.read(id)
    +  if let cached = await cache.workspace(id), !cached.isStale {
    +    return cached
    +  }
    +  let fresh = try await loader.read(id)
    +  await cache.store(fresh)
    +  return fresh
     }
    @@ -88,6 +100,9 @@ extension Cache {
       func workspace(_ id: Workspace.ID) async -> Workspace? {
    -    entries[id]
    +    guard let entry = entries[id] else { return nil }
    +    entry.touch()
    +    return entry.value
       }
    """

  private func loadDemo() {
    let now = Date()
    let link = URL(string: "https://github.com/ppazosp/gitisle")!
    let hour = 3600.0
    let prs = [
      PullRequest(
        id: "demo1", number: 428, repository: "orbit/web", title: "Speed up cold start",
        url: link, reviewRequested: true, checks: "SUCCESS",
        checkSummary: CheckSummary(passed: 6, failed: 0, pending: 0),
        updatedAt: now.addingTimeInterval(-0.4 * hour), author: "teammate"),
      PullRequest(
        id: "demo2", number: 431, repository: "orbit/web", title: "Add keyboard shortcuts",
        url: link, checks: "FAILURE", checkSummary: CheckSummary(passed: 4, failed: 1, pending: 0),
        updatedAt: now.addingTimeInterval(-1.2 * hour), author: "maya"),
      PullRequest(
        id: "demo3", number: 433, repository: "orbit/api", title: "Cache workspace metadata",
        url: link, checks: "SUCCESS", checkSummary: CheckSummary(passed: 5, failed: 0, pending: 0),
        autoMerge: true, queuePosition: 2, mergingSince: now.addingTimeInterval(-95),
        queueChecks: CheckSummary(passed: 3, failed: 0, pending: 2), queueState: "AWAITING_CHECKS",
        updatedAt: now.addingTimeInterval(-0.1 * hour),
        author: "maya",
        previews: [
          PreviewDeploy(
            name: "orbit-api", state: .building, since: now.addingTimeInterval(-96))
        ]),
      PullRequest(
        id: "demo4", number: 436, repository: "orbit/web", title: "Polish onboarding animations",
        url: link, reviewDecision: "REVIEW_REQUIRED", mergeStateStatus: "BLOCKED",
        checks: "PENDING", checkSummary: CheckSummary(passed: 2, failed: 0, pending: 3),
        autoMerge: true, updatedAt: now.addingTimeInterval(-2 * hour), author: "maya",
        previews: [
          PreviewDeploy(
            name: "orbit-web", state: .ready,
            url: URL(string: "https://orbit-web-git-436.vercel.app")),
          PreviewDeploy(
            name: "orbit-docs", state: .ready,
            url: URL(string: "https://orbit-docs-git-436.vercel.app")),
        ]),
      PullRequest(
        id: "demo5", number: 437, repository: "orbit/api", title: "Sketch the usage dashboard",
        url: link, isDraft: true, checks: "SUCCESS",
        checkSummary: CheckSummary(passed: 5, failed: 0, pending: 0),
        updatedAt: now.addingTimeInterval(-26 * hour), author: "maya"),
      PullRequest(
        id: "demo6", number: 425, repository: "orbit/web", title: "Ship the notch island",
        url: link, state: "MERGED", checks: "SUCCESS",
        checkSummary: CheckSummary(passed: 6, failed: 0, pending: 0),
        updatedAt: now.addingTimeInterval(-3 * hour), mergedAt: now.addingTimeInterval(-3 * hour),
        author: "maya"),
    ]
    // When each was opened, so the tree's branches start somewhere.
    let opened: [String: Double] = [
      "demo1": 22, "demo2": 46, "demo3": 60, "demo4": 75, "demo5": 100, "demo6": 130,
    ]
    // Each PR on its own branch; #431 is built on #436's.
    let branched = prs.map { pr in
      var pr = pr
      pr.createdAt = opened[pr.id].map { now.addingTimeInterval(-$0 * hour) }
      pr.headRefName = "\(pr.author ?? "maya")/\(pr.number)"
      pr.baseRefName = pr.id == "demo2" ? "maya/436" : "main"
      // The same size as their example pages.
      (pr.additions, pr.deletions, pr.changedFiles, pr.commitCount) = (342, 61, 9, 6)
      return pr
    }
    setGitHub(
      GitHubSnapshot(
        login: "maya", pullRequests: branched,
        mergedHistory: MergedHistory(nextCursor: "demo-older")))
    // Recent notifications, newest first, for the open island's inbox.
    let recent: [(PRStatus, Double)] = [
      (.merged, 3), (.failed, 5), (.previewReady, 7), (.review, 20), (.opened, 26),
    ]
    events = recent.compactMap { kind, hours in
      guard var event = demoEvent(kind) else { return nil }
      event.id = "demo-\(kind.rawValue)"
      event.occurredAt = now.addingTimeInterval(-hours * hour)
      return event
    }
    dismissed = []
  }
}

/// Whose checks are shown, and where their control is in the island.
struct ChecksPreview: Equatable {
  let prID: String
  /// The merge queue run's checks, rather than the PR's own.
  let queue: Bool
  let liveBar: Bool
  var anchor: CGRect
  var pinned = false

  var key: String { Self.key(prID, queue: queue) }

  func matches(_ other: ChecksPreview) -> Bool { key == other.key && liveBar == other.liveBar }

  static func key(_ id: String, queue: Bool) -> String { queue ? "\(id)/queue" : id }

  /// The island's coordinate space, where rings are measured.
  static let space = "island"
}
