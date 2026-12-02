import Foundation
import Testing

@testable import IslandCore

struct PullRequestDetailsTests {
  private func checkRun(
    _ name: String, workflow: String = "CI", conclusion: String? = "FAILURE",
    status: String = "COMPLETED", annotations: [[String: Any]] = []
  ) -> [String: Any] {
    [
      "__typename": "CheckRun", "name": name, "status": status, "conclusion": conclusion as Any,
      "detailsUrl": "https://github.com/example/app/actions/runs/1/job/2",
      "startedAt": "2026-10-13T10:00:00Z", "completedAt": "2026-10-13T10:05:01Z",
      "annotations": ["nodes": annotations],
      "checkSuite": ["workflowRun": ["workflow": ["name": workflow]]],
    ]
  }

  private func annotation(_ path: String, _ line: Int, _ message: String, level: String = "FAILURE")
    -> [String: Any]
  {
    [
      "annotationLevel": level, "path": path, "message": message,
      "location": ["start": ["line": line]],
    ]
  }

  /// The shape a failed run on a real PR came back in.
  private var node: [String: Any] {
    [
      "id": "PR1",
      "author": [
        "login": "person", "avatarUrl": "https://avatars.githubusercontent.com/u/1?v=4",
      ],
      "baseRefName": "main", "headRefName": "feature", "createdAt": "2026-10-13T09:00:00Z",
      "additions": 120, "deletions": 8, "changedFiles": 2,
      "files": [
        "nodes": [
          [
            "path": "Sources/Cache.swift", "additions": 100, "deletions": 8,
            "changeType": "MODIFIED",
          ],
          ["path": "Sources/New.swift", "additions": 20, "deletions": 0, "changeType": "ADDED"],
        ]
      ],
      "reviewRequests": [
        "nodes": [
          [
            "requestedReviewer": [
              "login": "maya", "avatarUrl": "https://evil.example/u/2.png",
            ]
          ],
          ["requestedReviewer": ["name": "core"]],
        ]
      ],
      "latestReviews": [
        "nodes": [
          ["author": ["login": "sam"], "state": "APPROVED", "submittedAt": "2026-10-13T11:00:00Z"],
          // Review bots count as reviewers too.
          [
            "author": ["__typename": "Bot", "login": "review-bot"],
            "state": "COMMENTED", "submittedAt": "2026-10-13T11:05:00Z",
          ],
        ]
      ],
      "comments": ["totalCount": 7],
      "commits": [
        "totalCount": 3,
        "nodes": [
          [
            "commit": [
              "statusCheckRollup": [
                "contexts": [
                  "nodes": [
                    checkRun(
                      "CI Success",
                      annotations: [
                        annotation(".github", 30, "Process completed with exit code 1.")
                      ]),
                    checkRun("lint", conclusion: "SUCCESS"),
                    checkRun(
                      "unit",
                      annotations: [
                        annotation(".github", 25684, "Process completed with exit code 1."),
                        annotation(
                          "apps/web/lib/logger.ts", 24,
                          "Error: [vitest] No \"isVercelIntegration\" export is defined"),
                        annotation(
                          "apps/web/lib/logger.ts", 24,
                          "Error: [vitest] No \"isVercelIntegration\" export is defined"),
                        annotation(
                          ".github", 1, "The ubuntu-latest label will migrate", level: "NOTICE"),
                      ]),
                    checkRun("e2e", conclusion: nil, status: "IN_PROGRESS"),
                    [
                      "__typename": "StatusContext", "context": "Vercel", "state": "FAILURE",
                      "targetUrl": "https://vercel.com/example/app/1",
                      "description": "Deployment has failed",
                    ],
                  ]
                ]
              ]
            ]
          ]
        ],
      ],
    ]
  }

  @Test func detailsDecodeEverythingThePageShows() throws {
    let details = try GitHubService.decodeDetails(node)
    #expect(details.author == "person")
    #expect(details.authorAvatar?.host() == "avatars.githubusercontent.com")
    #expect(details.additions == 120 && details.deletions == 8 && details.changedFiles == 2)
    #expect(details.files.map(\.path) == ["Sources/Cache.swift", "Sources/New.swift"])
    #expect(details.files.map(\.kind) == [.modified, .added])
    // Avatars come only from GitHub's avatar host.
    #expect(details.requestedReviewers == [.init(name: "maya"), .init(name: "core")])
    #expect(details.reviews.map(\.author) == ["sam", "review-bot"])
    #expect(details.commentCount == 7)
    #expect(details.commitCount == 3)
    #expect(details.checks.count == 5)
  }

  @Test func errorsDropRunnerNoiseAndRepeats() throws {
    let unit = try #require(
      try GitHubService.decodeDetails(node).checks.first { $0.name == "unit" })
    #expect(unit.errors.map(\.location) == ["logger.ts:24"])
    #expect(
      Check.Annotation(path: ".github", line: 2190, message: "Type error\n at x").location == nil)
    #expect(
      Check.Annotation(path: "a.ts", line: 1, message: "TypeError: x\n ❯ trace").headline
        == "TypeError: x")
    #expect(
      Check(name: "typecheck / typecheck", workflow: "CI", outcome: .failed).title
        == "CI / typecheck")
    #expect(unit.errors.first?.message.hasPrefix("Error: [vitest]") == true)
    #expect(unit.title == "CI / unit" && unit.duration == 301)
  }

  @Test func realFailuresComeFirstAndSummaryChecksLast() throws {
    let details = try GitHubService.decodeDetails(node)
    #expect(details.sortedChecks.map(\.name) == ["unit", "Vercel", "CI Success", "e2e", "lint"])
    #expect(details.failingChecks.map(\.name) == ["unit", "Vercel"])
    let vercel = try #require(details.checks.first { $0.name == "Vercel" })
    #expect(vercel.summary == "Deployment has failed" && vercel.workflow == nil)
  }

  @Test func aCheckThatOnlyCountsOthersIsASummary() {
    let gate = Check(
      name: "All required checks pass", outcome: .failed,
      errors: [.init(path: ".github", line: 119, message: "1 job(s) failed: contributor-check")])
    let real = Check(name: "check-attribution", outcome: .failed)
    #expect(gate.isSummary && !real.isSummary)
    let details = PullRequestDetails(id: "PR", checks: [gate, real])
    // The real failure leads even though it reports no errors of its own.
    #expect(details.failingChecks.map(\.name) == ["check-attribution"])
  }

  @Test func failedActionsRunsAreWhatRerunFailedRunsOnce() throws {
    var unit = checkRun("unit")
    unit["checkSuite"] = ["workflowRun": ["databaseId": 41, "workflow": ["name": "CI"]]]
    var e2e = checkRun("e2e")
    e2e["checkSuite"] = ["workflowRun": ["databaseId": 41, "workflow": ["name": "CI"]]]
    var lint = checkRun("lint", conclusion: "SUCCESS")
    lint["checkSuite"] = ["workflowRun": ["databaseId": 7, "workflow": ["name": "Lint"]]]
    var deploy = checkRun("deploy", workflow: "Deploy")
    deploy["checkSuite"] = ["workflowRun": ["databaseId": 9, "workflow": ["name": "Deploy"]]]
    let vercel: [String: Any] = [
      "__typename": "StatusContext", "context": "Vercel", "state": "FAILURE",
      "targetUrl": "https://vercel.com/x", "description": "Deployment has failed",
    ]
    let checks = [unit, e2e, lint, deploy, vercel].compactMap(GitHubService.decodeCheck)
    #expect(checks.first?.runID == 41)
    #expect(checks.last?.runID == nil)
    // Two failed jobs in one run count once; a passing run and Vercel's status are left out.
    #expect(Check.failedRunIDs(checks) == [9, 41])
    #expect(Check.failedRunIDs(checks.filter { $0.runID == nil }).isEmpty)
  }

  @Test func outcomesCoverEveryStateGitHubReports() {
    #expect(Check.outcome(status: "COMPLETED", conclusion: "TIMED_OUT") == .failed)
    #expect(Check.outcome(status: "COMPLETED", conclusion: "SUCCESS") == .passed)
    #expect(Check.outcome(status: "COMPLETED", conclusion: "SKIPPED") == .skipped)
    #expect(Check.outcome(status: "QUEUED", conclusion: nil) == .running)
    #expect(Check.outcome(state: "ERROR") == .failed && Check.outcome(state: "PENDING") == .running)
  }
}

struct PullRequestCommentsTests {
  @Test func commentsAndReviewVerdictsMergeByTime() {
    let conversation: [[String: Any]] = (0..<3).map { index in
      [
        "author": ["login": "maya"], "bodyText": "Comment \(index)",
        "createdAt": "2026-12-01T10:0\(index):00Z",
        "url": "https://github.com/o/r/pull/1#issuecomment-\(index)",
        "reactionGroups": [
          ["content": "THUMBS_UP", "reactors": ["totalCount": index]],
          ["content": "UNKNOWN", "reactors": ["totalCount": 4]],
        ],
      ]
    }
    let reviews: [[String: Any]] = [
      [
        "author": ["login": "lena"], "state": "APPROVED", "bodyText": "",
        "submittedAt": "2026-12-01T10:30:00Z",
      ],
      // A review that only commented, with nothing to say, adds nothing.
      [
        "author": ["login": "sam"], "state": "COMMENTED", "bodyText": "",
        "submittedAt": "2026-12-01T10:31:00Z",
      ],
    ]
    let comments = GitHubService.comments(conversation: conversation, reviews: reviews)
    #expect(comments.map(\.author) == ["maya", "maya", "maya", "lena"])
    #expect(comments.last?.verdict == "APPROVED")
    // Only reactions someone gave, as emoji.
    #expect(comments[0].reactions.isEmpty)
    #expect(comments[2].reactions == [.init(emoji: "👍", count: 2)])
  }

  @Test func olderPagesJoinTheLatestWithoutRepeats() {
    let a = PullRequestDetails.Comment(
      author: "a", body: "1", createdAt: Date(timeIntervalSince1970: 1),
      url: URL(string: "https://x/1"))
    let b = PullRequestDetails.Comment(
      author: "b", body: "2", createdAt: Date(timeIntervalSince1970: 2),
      url: URL(string: "https://x/2"))
    var edited = b
    edited.body = "2, edited"
    let merged = PullRequestDetails.Comment.merge([b, a], [edited])
    #expect(merged.map(\.body) == ["1", "2, edited"])
  }

  @Test func blankRunsCloseUp() {
    #expect(PullRequestDetails.Comment.tidy("\n Hi  \n\n\n\nthere\n") == "Hi\n\nthere")
  }
}

struct RefreshBudgetTests {
  @Test func aPageReadMomentsAgoWaitsOutTheRestOfItsInterval() {
    let now = Date()
    // Read 4 seconds ago with a 10 second refresh: wait 6 more, no read on return.
    #expect(
      PullRequestDetails.refetchDelay(fetchedAt: now - 4, interval: 10, now: now) == 6)
    // Older than the interval: read right away.
    #expect(PullRequestDetails.refetchDelay(fetchedAt: now - 30, interval: 10, now: now) == 0)
    // A clock that moved backwards waits one interval rather than reading in a loop.
    #expect(PullRequestDetails.refetchDelay(fetchedAt: now + 5, interval: 10, now: now) == 10)
  }

  @Test func theBudgetSaysHowMuchOfTheHourIsSpent() {
    #expect(RateBudget(remaining: 5000, resetAt: Date()).used == 0)
    #expect(RateBudget(remaining: 1250, resetAt: Date()).used == 0.75)
    #expect(RateBudget(remaining: 0, resetAt: Date(), limit: 0).used == 0)
  }
}
