import Foundation
import Testing

@testable import IslandCore

struct PRActionsTests {
  private func state(
    open: Bool = true, draft: Bool = false, canUpdate: Bool = true, canPush: Bool = true,
    canEnable: Bool = true, canDisable: Bool = false, auto: Bool = false, inQueue: Bool = false,
    queue: Bool = false, merge: String = "CLEAN", stacked: Bool = false, admin: Bool = false
  ) -> PRActionState {
    PRActionState(
      isOpen: open, isDraft: draft, headOID: "abc123", canUpdate: canUpdate, canPush: canPush,
      canEnableAutoMerge: canEnable, canDisableAutoMerge: canDisable, autoMergeOn: auto,
      inQueue: inQueue, queueEnabled: queue, mergeStateStatus: merge, mergeMethod: "SQUASH",
      inStack: stacked, canMergeAsAdmin: admin)
  }

  @Test func anAdminCanMergePastTheQueueBehindTheConfirmation() throws {
    let admin = state(queue: true, admin: true)
    #expect(PRAction.available(admin) == [.enqueue, .merge, .convertToDraft])
    #expect(PRAction.merge.label(state: admin) == "Merge now")
    #expect(PRAction.merge.needsConfirmation)
    // Not an admin: only the queue.
    #expect(PRAction.available(state(queue: true)) == [.enqueue, .convertToDraft])
    let request = try #require(
      GitHubService.restMerge(.merge, repository: "o/r", number: 7, state: admin))
    #expect(request.fields.map(\.key) == ["sha", "merge_action", "bypass_rules", "merge_method"])
    #expect(request.fields.map(\.value) == ["abc123", "direct_merge", "true", "squash"])
  }

  @Test func aStackedPROffersNoAutoMerge() {
    // GitHub says auto-merge is allowed on a stacked PR, then refuses it.
    #expect(PRAction.available(state(merge: "BLOCKED", stacked: true)) == [.convertToDraft])
    #expect(
      PRAction.available(state(queue: true, merge: "BEHIND", stacked: true)) == [.convertToDraft])
    // Merging or queueing it when green is still offered.
    #expect(PRAction.available(state(queue: true, stacked: true)) == [.enqueue, .convertToDraft])
  }

  @Test func eachStateOffersItsNextStepFirst() {
    // Closed or merged: nothing to do.
    #expect(PRAction.available(state(open: false)).isEmpty)
    // A draft only goes to review, and only if you can edit it.
    #expect(PRAction.available(state(draft: true)) == [.readyForReview])
    #expect(PRAction.available(state(draft: true, canUpdate: false)).isEmpty)
    // Green, no queue: merge, or back to draft.
    #expect(PRAction.available(state()) == [.merge, .convertToDraft])
    // Not green yet: auto-merge instead of a merge GitHub would refuse.
    #expect(PRAction.available(state(merge: "BLOCKED")) == [.enableAutoMerge, .convertToDraft])
    #expect(
      PRAction.available(state(canDisable: true, auto: true)) == [
        .disableAutoMerge, .convertToDraft,
      ])
    // With a merge queue: queue it when green, otherwise let auto-merge queue it.
    #expect(PRAction.available(state(queue: true)) == [.enqueue, .convertToDraft])
    #expect(
      PRAction.available(state(queue: true, merge: "BEHIND")) == [
        .enableAutoMerge, .convertToDraft,
      ])
    // Queued: only leaving the queue; a queued PR can't go back to draft.
    #expect(PRAction.available(state(inQueue: true, queue: true)) == [.dequeue])
    // Without write access, nothing that merges.
    #expect(PRAction.available(state(canPush: false, canEnable: false)) == [.convertToDraft])
  }

  @Test func aMergeWaitingForGitHubSitsInTheMergingColumn() {
    let url = URL(string: "https://github.com/o/r/pull/1")!
    var pr = PullRequest(
      id: "a", number: 1, repository: "o/r", title: "", url: url, mergeStateStatus: "CLEAN")
    #expect(pr.boardGroup == .open)
    pr.mergeRequested = true
    #expect(pr.isMerging)
    #expect(pr.boardGroup == .merging)
    #expect(pr.group == .merging)
    // Merged once GitHub has made it.
    let merged = pr.after(.merge, queuePosition: 1)
    #expect(merged.boardGroup == .merged)
    #expect(merged.mergeRequested == nil)
  }

  @Test func onlyMergingAsksToConfirm() {
    #expect(PRAction.allCases.filter(\.needsConfirmation) == [.merge])
  }

  @Test func mutationsTargetThePRAndTheCommitYouSaw() {
    let s = state()
    let (merge, mergeVars) = PRAction.merge.mutation(pullRequestID: "PR_1", state: s)
    #expect(merge.contains("mergePullRequest"))
    #expect(mergeVars["head"] as? String == "abc123")
    #expect(mergeVars["method"] as? String == "SQUASH")
    let (queue, queueVars) = PRAction.enqueue.mutation(pullRequestID: "PR_1", state: s)
    #expect(queue.contains("enqueuePullRequest"))
    #expect(queueVars["head"] as? String == "abc123")
    let (ready, readyVars) = PRAction.readyForReview.mutation(pullRequestID: "PR_1", state: s)
    #expect(ready.contains("markPullRequestReadyForReview"))
    #expect(readyVars["id"] as? String == "PR_1")
    #expect(
      PRAction.dequeue.mutation(pullRequestID: "PR_1", state: s).0.contains(
        "dequeuePullRequest(input: {id: $id})"))
  }

  @Test func theActionStateComesFromThePage() {
    let node: [String: Any] = [
      "state": "OPEN", "isDraft": false, "headRefOid": "abc123", "mergeStateStatus": "BLOCKED",
      "isMergeQueueEnabled": true, "viewerCanUpdate": true, "viewerCanEnableAutoMerge": true,
      "viewerCanDisableAutoMerge": false, "autoMergeRequest": NSNull(), "mergeQueueEntry": NSNull(),
      "repository": ["viewerPermission": "WRITE", "viewerDefaultMergeMethod": "SQUASH"],
    ]
    let state = GitHubService.actionState(node)
    #expect(state?.canPush == true)
    #expect(state?.autoMergeOn == false)
    #expect(state?.inQueue == false)
    #expect(state?.queueEnabled == true)
    #expect(state.map(PRAction.available) == [.enableAutoMerge, .convertToDraft])
    var readOnly = node
    readOnly["repository"] = ["viewerPermission": "READ", "viewerDefaultMergeMethod": "MERGE"]
    #expect(GitHubService.actionState(readOnly)?.canPush == false)
    #expect(GitHubService.actionState(["state": "OPEN"]) == nil)
    #expect(state?.inStack == false)
    var stacked = node
    stacked["stack"] = ["id": "PRS_1"]
    #expect(GitHubService.actionState(stacked).map(PRAction.available) == [.convertToDraft])
  }

  @Test func aStackedPRMergesThroughGitHubsBackgroundMerge() throws {
    let stacked = state(queue: true, stacked: true)
    let queued = try #require(
      GitHubService.restMerge(.enqueue, repository: "o/r", number: 7, state: stacked))
    #expect(queued.path == "repos/o/r/pulls/7/merge-async")
    #expect(queued.fields.map(\.key) == ["sha", "merge_action"])
    #expect(queued.fields.map(\.value) == ["abc123", "merge_queue"])
    let merged = try #require(
      GitHubService.restMerge(.merge, repository: "o/r", number: 7, state: state(stacked: true)))
    #expect(merged.fields.map(\.value) == ["abc123", "default", "squash"])
    // Not stacked, or not a merge: the usual GraphQL call.
    #expect(GitHubService.restMerge(.merge, repository: "o/r", number: 7, state: state()) == nil)
    #expect(
      GitHubService.restMerge(.convertToDraft, repository: "o/r", number: 7, state: stacked)
        == nil)
    // Nothing that isn't "owner/name" reaches the path.
    #expect(
      GitHubService.restMerge(.merge, repository: "o/../x", number: 7, state: stacked) == nil)
  }

  @Test func awayFromThePageAnAdminCantMergePastTheQueue() {
    // The page offers an admin's merge past the queue; the list, its menus and the board don't.
    let admin = state(queue: true, admin: true)
    #expect(PRAction.quick(admin) == [.enqueue, .convertToDraft])
    // Without a queue, a merge is an ordinary merge and is offered everywhere.
    #expect(PRAction.quick(state()) == [.merge, .convertToDraft])
    #expect(PRAction.quick(state(draft: true)) == [.readyForReview])
  }

  @Test func aDropOnAColumnMakesTheChangeThatLeadsThere() {
    #expect(PRAction.move(to: .open, state: state(draft: true)) == .readyForReview)
    #expect(PRAction.move(to: .draft, state: state()) == .convertToDraft)
    #expect(PRAction.move(to: .merging, state: state(queue: true)) == .enqueue)
    #expect(
      PRAction.move(to: .merging, state: state(queue: true, merge: "BLOCKED")) == .enableAutoMerge)
    #expect(PRAction.move(to: .open, state: state(inQueue: true, queue: true)) == .dequeue)
    #expect(
      PRAction.move(to: .open, state: state(canDisable: true, auto: true)) == .disableAutoMerge)
    // A merge comes back for the caller to confirm; never an admin's merge past the queue.
    #expect(PRAction.move(to: .merged, state: state()) == .merge)
    #expect(PRAction.move(to: .merging, state: state()) == .merge)
    #expect(PRAction.move(to: .merged, state: state(queue: true, admin: true)) == nil)
    // Nothing GitHub allows: a draft can't go straight to merging, nor a queued PR to draft.
    #expect(PRAction.move(to: .merging, state: state(draft: true)) == nil)
    #expect(PRAction.move(to: .draft, state: state(inQueue: true, queue: true)) == nil)
    #expect(PRAction.move(to: .open, state: state(draft: true, canUpdate: false)) == nil)
  }

  @Test func aChangeShowsAtOnceUntilGitHubsListCatchesUp() throws {
    let url = try #require(URL(string: "https://github.com/o/r/pull/7"))
    let draft = PullRequest(
      id: "PR_7", number: 7, repository: "o/r", title: "Example", url: url, isDraft: true,
      checks: "SUCCESS")
    let ready = draft.after(.readyForReview, queuePosition: 1)
    #expect(ready.group == .open)
    // Into the queue at its end, and out again.
    let queued = ready.after(.enqueue, queuePosition: 3)
    #expect(queued.queuePosition == 3)
    #expect(queued.group == .merging)
    #expect(queued.after(.dequeue, queuePosition: 1).group == .open)
    #expect(ready.after(.convertToDraft, queuePosition: 1).group == .draft)
    #expect(ready.after(.merge, queuePosition: 1).group == .merged)
    // GitHub's own read wins over the guess: auto-merge on, not yet in the queue.
    let fresh = state(canDisable: true, auto: true, merge: "BLOCKED")
    let read = queued.with(fresh, queuePosition: 9)
    #expect(read.autoMerge)
    #expect(read.queuePosition == nil)
  }

  @Test func aPredictedChangeAgreesWithThePredictedPR() throws {
    let url = try #require(URL(string: "https://github.com/o/r/pull/7"))
    // From each state, every change offered leaves the PR and what you can do next agreeing,
    // so the menus and the board can act on it again before GitHub answers.
    let starts: [(PullRequest, PRActionState)] = [
      (
        PullRequest(
          id: "a", number: 1, repository: "o/r", title: "", url: url, isDraft: true,
          headOID: "abc123"), state(draft: true)
      ),
      (
        PullRequest(id: "b", number: 2, repository: "o/r", title: "", url: url, headOID: "abc123"),
        state(queue: true)
      ),
      (
        PullRequest(id: "c", number: 3, repository: "o/r", title: "", url: url, headOID: "abc123"),
        state(merge: "BLOCKED")
      ),
      (
        PullRequest(
          id: "d", number: 4, repository: "o/r", title: "", url: url, headOID: "abc123",
          queuePosition: 1), state(inQueue: true, queue: true)
      ),
      (
        PullRequest(
          id: "e", number: 5, repository: "o/r", title: "", url: url, headOID: "abc123",
          autoMerge: true), state(canDisable: true, auto: true, merge: "BLOCKED")
      ),
    ]
    for (pr, start) in starts {
      for action in PRAction.quick(start) where action != .merge {
        let next = pr.after(action, queuePosition: 1)
        let predicted = start.after(action)
        #expect(predicted.isDraft == next.isDraft, "\(action) on \(pr.id)")
        #expect(predicted.autoMergeOn == next.autoMerge, "\(action) on \(pr.id)")
        #expect(predicted.inQueue == (next.queuePosition != nil), "\(action) on \(pr.id)")
      }
    }
  }

  @Test func theBoardShowsAutoMergePRsAsMerging() throws {
    let url = try #require(URL(string: "https://github.com/o/r/pull/7"))
    let waiting = PullRequest(
      id: "w", number: 7, repository: "o/r", title: "", url: url, checks: "PENDING",
      autoMerge: true)
    // The list keeps it open; the board, where turning auto-merge on is a drop on Merging,
    // shows it there.
    #expect(waiting.group == .open)
    #expect(waiting.boardGroup == .merging)
    #expect(
      PRAction.move(to: .open, state: state(canDisable: true, auto: true)) == .disableAutoMerge)
  }
}
