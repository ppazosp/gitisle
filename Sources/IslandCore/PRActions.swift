import Foundation

/// What a PR's page needs to offer the next steps: its state, and what GitHub lets you do.
public struct PRActionState: Equatable, Sendable {
  public var isOpen: Bool
  public var isDraft: Bool
  /// Merged, so it can be reverted.
  public var isMerged: Bool
  /// The commit you are looking at; a merge only goes through if it's still the head.
  public var headOID: String
  /// You can edit the PR: mark it ready, or turn it back into a draft.
  public var canUpdate: Bool
  /// You can write to the repository: merge, or use its merge queue.
  public var canPush: Bool
  public var canEnableAutoMerge: Bool
  public var canDisableAutoMerge: Bool
  public var autoMergeOn: Bool
  public var inQueue: Bool
  /// The base branch merges through a merge queue.
  public var queueEnabled: Bool
  /// GitHub's merge state: CLEAN, UNSTABLE and HAS_HOOKS can merge now.
  public var mergeStateStatus: String
  /// SQUASH, MERGE or REBASE, as you last merged in this repository.
  public var mergeMethod: String
  /// Part of a GitHub stack. GitHub turns auto-merge down for these, though it says you can.
  public var inStack: Bool
  /// You may merge past the branch's rules, such as its merge queue, as GitHub's admin merge.
  public var canMergeAsAdmin: Bool
  /// You may close it: its author can, and so can anyone who can triage the repository.
  public var canClose: Bool

  public init(
    isOpen: Bool, isDraft: Bool, headOID: String, canUpdate: Bool, canPush: Bool,
    canEnableAutoMerge: Bool, canDisableAutoMerge: Bool, autoMergeOn: Bool, inQueue: Bool,
    queueEnabled: Bool, mergeStateStatus: String, mergeMethod: String, inStack: Bool = false,
    canMergeAsAdmin: Bool = false, isMerged: Bool = false, canClose: Bool = false
  ) {
    self.isOpen = isOpen
    self.isDraft = isDraft
    self.isMerged = isMerged
    self.headOID = headOID
    self.canUpdate = canUpdate
    self.canPush = canPush
    self.canEnableAutoMerge = canEnableAutoMerge
    self.canDisableAutoMerge = canDisableAutoMerge
    self.autoMergeOn = autoMergeOn
    self.inQueue = inQueue
    self.queueEnabled = queueEnabled
    self.mergeStateStatus = mergeStateStatus
    self.mergeMethod = mergeMethod
    self.inStack = inStack
    self.canMergeAsAdmin = canMergeAsAdmin
    self.canClose = canClose
  }

  /// GitHub reports auto-merge as allowed on a stacked PR, then refuses it.
  public var autoMergeAllowed: Bool { canEnableAutoMerge && !inStack }

  /// Checks and reviews let it merge now, as GitHub's green merge button does.
  public var mergeableNow: Bool { ["CLEAN", "UNSTABLE", "HAS_HOOKS"].contains(mergeStateStatus) }
}

/// The changes GitIsle can make to a PR, each one click on GitHub.
public enum PRAction: String, CaseIterable, Sendable {
  case readyForReview, convertToDraft, enableAutoMerge, disableAutoMerge, enqueue, dequeue, merge,
    close, revert

  /// The action's name on this PR. Merging past a merge queue says so.
  public func label(state: PRActionState) -> String {
    guard state.queueEnabled else { return label(method: state.mergeMethod) }
    // As GitHub words it on a branch with a merge queue.
    switch self {
    case .merge: return "Merge now"
    case .enableAutoMerge: return "Merge when ready"
    case .disableAutoMerge: return "Cancel merge when ready"
    default: return label(method: state.mergeMethod)
    }
  }

  public func label(method: String) -> String {
    switch self {
    case .readyForReview: "Ready for review"
    case .convertToDraft: "Convert to draft"
    case .enableAutoMerge: "Enable auto-merge"
    case .disableAutoMerge: "Disable auto-merge"
    case .enqueue: "Add to merge queue"
    case .dequeue: "Remove from queue"
    case .merge:
      switch method {
      case "SQUASH": "Squash and merge"
      case "REBASE": "Rebase and merge"
      default: "Merge"
      }
    case .close: "Close pull request"
    case .revert: "Revert"
    }
  }

  /// What the footer says once GitHub has it.
  public var done: String {
    switch self {
    case .readyForReview: "Marked ready for review"
    case .convertToDraft: "Converted to draft"
    case .enableAutoMerge: "Auto-merge on"
    case .disableAutoMerge: "Auto-merge off"
    case .enqueue: "Added to the merge queue"
    case .dequeue: "Removed from the merge queue"
    case .merge: "Merged"
    case .close: "Closed"
    case .revert: "Opened a draft that reverts it"
    }
  }

  /// Merging can't be undone, so on the PR's page it takes a press and hold.
  public var needsConfirmation: Bool { self == .merge }

  /// The actions that apply now, the usual next step first and closing last. A merged PR can
  /// be reverted by anyone who can push to its repository, as on GitHub.
  public static func available(_ state: PRActionState) -> [PRAction] {
    guard state.isOpen else { return state.isMerged && state.canPush ? [.revert] : [] }
    // A PR in the merge queue leaves it before it closes, as it does before turning to draft.
    let close: [PRAction] = state.canClose && !state.inQueue ? [.close] : []
    if state.isDraft { return (state.canUpdate ? [.readyForReview] : []) + close }
    var actions: [PRAction] = []
    if state.inQueue {
      if state.canPush { actions.append(.dequeue) }
    } else if state.autoMergeOn {
      if state.canDisableAutoMerge { actions.append(.disableAutoMerge) }
    } else if state.queueEnabled {
      // A queue takes a PR that can merge now; otherwise auto-merge queues it once it can.
      if state.canPush && state.mergeableNow {
        actions.append(.enqueue)
      } else if state.autoMergeAllowed {
        actions.append(.enableAutoMerge)
      }
      // As GitHub offers admins: merge now, past the queue, behind the same confirmation.
      if state.canPush && state.canMergeAsAdmin { actions.append(.merge) }
    } else {
      if state.canPush && state.mergeableNow { actions.append(.merge) }
      if state.autoMergeAllowed && !state.mergeableNow { actions.append(.enableAutoMerge) }
    }
    if state.canUpdate && !state.inQueue { actions.append(.convertToDraft) }
    return actions + close
  }

  /// The changes offered away from the PR's page: on a list row's state menu, its right-click
  /// menu and the board. All of `available` but an admin's merge past the merge queue, which
  /// stays on the page.
  public static func quick(_ state: PRActionState) -> [PRAction] {
    available(state).filter { !($0 == .merge && state.queueEnabled) }
  }

  /// The change that takes a PR to a board column, if GitHub allows it now: the queue where the
  /// branch has one, otherwise a merge. Never an admin's merge past the queue.
  public static func move(to group: PRGroup, state: PRActionState) -> PRAction? {
    let wanted: [PRAction] =
      switch group {
      case .draft: [.convertToDraft]
      case .open: [.readyForReview, .dequeue, .disableAutoMerge]
      case .merging: [.enqueue, .enableAutoMerge, .merge]
      case .merged: [.merge]
      }
    let offered = quick(state)
    return wanted.first(where: offered.contains)
  }

  /// The GraphQL mutation that makes the change, and its variables.
  public func mutation(pullRequestID id: String, state: PRActionState) -> (String, [String: Any]) {
    switch self {
    case .readyForReview:
      return (
        "mutation($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id}) { clientMutationId } }",
        ["id": id]
      )
    case .convertToDraft:
      return (
        "mutation($id: ID!) { convertPullRequestToDraft(input: {pullRequestId: $id}) { clientMutationId } }",
        ["id": id]
      )
    case .enableAutoMerge:
      return (
        """
        mutation($id: ID!, $method: PullRequestMergeMethod!) {
          enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: $method}) { clientMutationId }
        }
        """, ["id": id, "method": state.mergeMethod]
      )
    case .disableAutoMerge:
      return (
        "mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }",
        ["id": id]
      )
    case .enqueue:
      return (
        """
        mutation($id: ID!, $head: GitObjectID!) {
          enqueuePullRequest(input: {pullRequestId: $id, expectedHeadOid: $head}) { clientMutationId }
        }
        """, ["id": id, "head": state.headOID]
      )
    case .dequeue:
      return (
        "mutation($id: ID!) { dequeuePullRequest(input: {id: $id}) { clientMutationId } }",
        ["id": id]
      )
    case .merge:
      // Only the commit you saw merges: a push since then makes GitHub refuse.
      return (
        """
        mutation($id: ID!, $method: PullRequestMergeMethod!, $head: GitObjectID!) {
          mergePullRequest(input: {pullRequestId: $id, mergeMethod: $method, expectedHeadOid: $head}) { clientMutationId }
        }
        """, ["id": id, "method": state.mergeMethod, "head": state.headOID]
      )
    case .close:
      return (
        "mutation($id: ID!) { closePullRequest(input: {pullRequestId: $id}) { clientMutationId } }",
        ["id": id]
      )
    case .revert:
      // As a draft, as GitHub's own revert button stops to let you write the PR before anyone
      // is asked to review it. It's marked ready for review from its own menu.
      return (
        """
        mutation($id: ID!) {
          revertPullRequest(input: {pullRequestId: $id, draft: true}) { revertPullRequest { number url } }
        }
        """, ["id": id]
      )
    }
  }
}

extension PRActionState {
  /// What you can do once a change is made, predicted, so the menus and the board can act on
  /// the PR again before GitHub's read of it comes back.
  public func after(_ action: PRAction) -> PRActionState {
    var next = self
    switch action {
    case .readyForReview:
      next.isDraft = false
    case .convertToDraft:
      next.isDraft = true
      next.autoMergeOn = false
      next.inQueue = false
    case .enableAutoMerge:
      next.autoMergeOn = true
      next.canDisableAutoMerge = true
    case .disableAutoMerge:
      next.autoMergeOn = false
    case .enqueue:
      next.inQueue = true
    case .dequeue:
      next.inQueue = false
      next.autoMergeOn = false
    case .merge:
      next.isOpen = false
      next.isMerged = true
    case .close:
      next.isOpen = false
    case .revert:
      // The revert is a PR of its own; this one stays merged.
      break
    }
    return next
  }
}

extension PullRequest {
  /// The PR as a change just made leaves it. GitHub's list comes from its search, which takes a
  /// while to catch up, so the island shows this until the list does. A PR joining a merge queue
  /// takes `queuePosition`, a guess until GitHub says.
  public func after(_ action: PRAction, queuePosition: Int, at now: Date = Date()) -> PullRequest {
    var next = self
    switch action {
    case .readyForReview:
      next.isDraft = false
    case .convertToDraft:
      next.isDraft = true
      next.autoMerge = false
      next.queuePosition = nil
    case .enableAutoMerge:
      next.autoMerge = true
    case .disableAutoMerge:
      next.autoMerge = false
    case .enqueue:
      next.queuePosition = queuePosition
      next.mergingSince = now
    case .dequeue:
      next.queuePosition = nil
      next.queueState = nil
      next.autoMerge = false
      next.mergingSince = nil
    case .merge:
      next.state = "MERGED"
      next.mergedAt = now
      next.queuePosition = nil
      next.mergeRequested = nil
    case .close:
      next.state = "CLOSED"
      next.queuePosition = nil
      next.autoMerge = false
      next.mergingSince = nil
    case .revert:
      break
    }
    return next
  }

  /// The PR as GitHub's own read of its state says it is now, for the parts the list shows.
  public func with(_ state: PRActionState, queuePosition: Int) -> PullRequest {
    var next = self
    next.isDraft = state.isDraft
    next.autoMerge = state.autoMergeOn
    next.queuePosition = state.inQueue ? (self.queuePosition ?? queuePosition) : nil
    if !state.inQueue { next.mergingSince = state.autoMergeOn ? next.mergingSince : nil }
    return next
  }
}

extension PullRequest {
  /// The board's column: a PR set to merge once its checks and reviews pass sits with the
  /// merging ones, where a drop that turns auto-merge on puts it.
  public var boardGroup: PRGroup? {
    isWaitingToMerge ? .merging : group
  }
}
