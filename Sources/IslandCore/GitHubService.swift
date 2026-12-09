import Foundation

public actor GitHubService {
  /// Searches read neither preview deploys nor the merge queue's checks, since each would add
  /// a point per page. Reads by ID read both: they cover the active PRs, which include every
  /// queued PR.
  private static let fields = fields(extras: false)
  private static let activeFields = fields(extras: true)

  private static func fields(extras: Bool) -> String {
    let queueCommit =
      extras
      ? """
      headCommit { statusCheckRollup {
          state
          contexts(first: 0) {
            checkRunCountsByState { state count }
            statusContextCountsByState { state count }
          }
        } }
      """ : ""
    return """
      fragment PRFields on PullRequest {
        id number title url state isDraft createdAt updatedAt mergedAt mergeable mergeStateStatus
        reviewDecision
        headRefOid headRefName baseRefName additions deletions changedFiles
        autoMergeRequest { enabledAt }
        mergeQueueEntry { position enqueuedAt state \(queueCommit) }
        repository { nameWithOwner owner { avatarUrl(size: 64) } }
        author { login avatarUrl(size: 64) }
        commits(last: 1) { totalCount nodes { commit { statusCheckRollup {
          state
          contexts(first: 0) {
            checkRunCountsByState { state count }
            statusContextCountsByState { state count }
          }
        } \(extras ? deployments : "") } } }
      }
      """
  }

  /// A commit's preview deploys, and its statuses, where Vercel reports a build in progress.
  private static let deployments = """
    deployments(last: 10) { nodes { environment latestStatus { state environmentUrl createdAt } } }
    status { contexts { context state description createdAt } }
    """

  /// A comment's fields, for the page and for older comments.
  private static let commentFields = """
    author { login avatarUrl(size: 64) } bodyText createdAt url \(reactions)
    """
  private static let reactions = "reactionGroups { content reactors { totalCount } }"

  private let transport: (@Sendable (Data) async throws -> Data)?
  /// Answers REST requests by path instead of `gh`, for tests.
  private let restTransport: (@Sendable (String) async throws -> Data)?
  /// Takes REST writes, as method and path, instead of `gh`, for tests.
  private let restWrite: (@Sendable (String, String) async throws -> Data)?
  /// The GraphQL budget GitHub reported with the last response, for pacing refreshes.
  public private(set) var budget: RateBudget?

  public init(
    transport: (@Sendable (Data) async throws -> Data)? = nil,
    restTransport: (@Sendable (String) async throws -> Data)? = nil,
    restWrite: (@Sendable (String, String) async throws -> Data)? = nil
  ) {
    self.transport = transport
    self.restTransport = restTransport
    self.restWrite = restWrite
  }

  public func fetch(selection: RepositorySelection, previous: GitHubSnapshot?) async throws
    -> GitHubSnapshot
  {
    let now = Date()
    let since = (previous?.mergedSweptAt ?? now).addingTimeInterval(-86_400)
      .formatted(.iso8601.year().month().day().dateSeparator(.dash))
    let groups =
      Self.openSearches(selection)
      + [("merged", "is:pr is:merged author:@me merged:>=\(since) sort:updated-desc")]
    var history: MergedHistory?
    var openSearchProgress: [String: OpenSearchProgress] = [:]
    var login = ""
    var prs: [String: PullRequest] = [:]
    var limited = false
    var fingerprint = SearchFingerprint()
    var sweptAll = true
    for (name, recentSearch) in groups {
      let isHistory = name == "merged"
      if isHistory, previous?.login == login, previous?.selection == selection.fingerprint {
        history = previous?.mergedHistory
      }
      let initialHistory = isHistory && history == nil
      let search = initialHistory ? Self.mergedSearch : recentSearch
      // The history's first read takes one page, and more come on demand. Later sweeps read
      // every merge since the last one, a few pages at most, so a busy day isn't left behind.
      let pageCount = isHistory ? (initialHistory ? 1 : Self.sweepPages) : Self.searchPages
      let query = Self.searchQuery(first: isHistory ? Self.mergedPageSize : Self.searchPage)
      var cursor: String?
      var seenCursors = Set<String>()
      var found = 0
      for page in 0..<pageCount {
        var variables: [String: Any] = ["search": search]
        if let cursor { variables["after"] = cursor }
        let response = try await request(query: query, variables: variables)
        guard let data = response["data"] as? [String: Any],
          let viewer = data["viewer"] as? [String: Any],
          let currentLogin = viewer["login"] as? String,
          let result = data["search"] as? [String: Any],
          let nodes = result["nodes"] as? [[String: Any]],
          let info = result["pageInfo"] as? [String: Any], let more = info["hasNextPage"] as? Bool
        else {
          throw ProcessFailure.failed("GitHub returned an incomplete pull request list.")
        }
        guard login.isEmpty || login == currentLogin else {
          throw ProcessFailure.failed("The GitHub account changed during refresh. Refresh again.")
        }
        login = currentLogin
        for (offset, node) in nodes.enumerated() {
          var pr = try Self.decode(node)
          pr.reviewRequested = name == "reviews" || prs[pr.id]?.reviewRequested == true
          prs[pr.id] = pr
          // The one-point check sees the head of each search, newest updates first: anything
          // that changes moves into it. Past the head, the full search every 10 minutes looks.
          if name != "merged", found + offset < SearchFingerprint.pageSize,
            let updatedAt = node["updatedAt"] as? String
          {
            fingerprint.add(id: pr.id, updatedAt: updatedAt, search: name)
          }
        }
        found += nodes.count
        if initialHistory {
          let next = more ? info["endCursor"] as? String : nil
          guard !more || next != nil else {
            throw ProcessFailure.failed("GitHub returned an invalid merge history cursor.")
          }
          history = MergedHistory(nextCursor: next)
          break
        }
        guard more else { break }
        if isHistory, page == pageCount - 1 {
          // More merged since the last sweep than it reads: the next sweep starts from the same
          // day again instead of moving on.
          sweptAll = false
          break
        }
        guard let next = info["endCursor"] as? String, seenCursors.insert(next).inserted else {
          throw ProcessFailure.failed("GitHub returned an invalid pagination cursor.")
        }
        if page == pageCount - 1 {
          let saved = previous?.openSearchProgress?[name]
          if previous?.login == login, previous?.selection == selection.fingerprint,
            let saved, saved.pages > pageCount
          {
            openSearchProgress[name] = saved
            limited = limited || saved.nextCursor != nil
          } else {
            openSearchProgress[name] = OpenSearchProgress(nextCursor: next, pages: pageCount)
            limited = true
          }
          break
        }
        cursor = next
      }
    }
    // PRs disappearing from open search may be merged, closed, or no longer searchable.
    // Read their identities explicitly; disappearance alone never means "merged".
    if let previous, previous.login == login, previous.selection == selection.fingerprint {
      let missing = previous.pullRequests.filter { $0.state == "OPEN" && prs[$0.id] == nil }
      for chunk in stride(from: 0, to: missing.count, by: 25) {
        let ids = Array(missing[chunk..<min(chunk + 25, missing.count)]).map(\.id)
        let extra = try await request(
          query:
            "query($ids: [ID!]!) { viewer { login } nodes(ids: $ids) { ...PRFields } }\n\(Self.fields)",
          variables: ["ids": ids])
        guard let extraData = extra["data"] as? [String: Any],
          (extraData["viewer"] as? [String: Any])?["login"] as? String == login,
          let nodes = extraData["nodes"] as? [Any]
        else {
          throw ProcessFailure.failed("GitHub could not verify recently changed PRs.")
        }
        for node in nodes {
          guard let value = node as? [String: Any] else { continue }
          let pr = try Self.decode(value)
          prs[pr.id] = pr
        }
      }
      // Older pages are added on demand and belong to this account.
      if previous.mergedHistory != nil {
        for pr in previous.pullRequests where pr.state == "MERGED" && prs[pr.id] == nil {
          prs[pr.id] = pr
        }
      }
    }
    // Searches don't read previews; keep those read for the same commit.
    if let previous, previous.login == login {
      let known = Dictionary(previous.pullRequests.map { ($0.id, $0) }) { first, _ in first }
      for (id, pr) in prs where pr.previews == nil {
        if let prior = known[id], prior.headOID == pr.headOID { prs[id]?.previews = prior.previews }
      }
    }
    // Nor the queue's checks; keep the last ones while a PR stays in the same entry.
    for old in previous?.pullRequests ?? [] where old.queueChecks != nil {
      guard var pr = prs[old.id], pr.queueChecks == nil, pr.queuePosition != nil,
        pr.mergingSince == old.mergingSince
      else { continue }
      pr.queueChecks = old.queueChecks
      prs[pr.id] = pr
    }
    return GitHubSnapshot(
      login: login, pullRequests: prs.values.sorted { $0.updatedAt > $1.updatedAt },
      selection: selection.fingerprint, isLimited: limited,
      mergedLimited: history?.nextCursor != nil,
      mergedSweptAt: sweptAll ? now : previous?.mergedSweptAt ?? now,
      searchFingerprint: fingerprint, mergedHistory: history, openSearchProgress: openSearchProgress
    )
  }

  /// Pages a sweep of recent merges reads at most.
  static let sweepPages = 4

  /// The existing search fragment costs one point with 74 merges, and two with 75.
  static let mergedPageSize = 74
  private static let mergedSearch = "is:pr is:merged author:@me sort:updated-desc"

  private static func searchQuery(first: Int) -> String {
    """
    query($search: String!, $after: String) {
      viewer { login }
      rateLimit { limit remaining resetAt }
      search(query: $search, type: ISSUE, first: \(first), after: $after) {
        nodes { ...PRFields }
        pageInfo { hasNextPage endCursor }
      }
    }
    \(fields)
    """
  }

  public func morePullRequests(
    after cursor: String, login: String, selection: RepositorySelection, openSearch: String? = nil
  ) async throws
    -> (pullRequests: [PullRequest], nextCursor: String?)
  {
    let searchQuery: String
    if let openSearch {
      guard let search = Self.openSearches(selection).first(where: { $0.0 == openSearch }) else {
        throw ProcessFailure.failed("The repository list changed. Refresh and try again.")
      }
      searchQuery = search.1
    } else {
      searchQuery = Self.mergedSearch
    }
    let response = try await request(
      query: Self.searchQuery(first: Self.mergedPageSize),
      variables: ["search": searchQuery, "after": cursor])
    guard let data = response["data"] as? [String: Any],
      (data["viewer"] as? [String: Any])?["login"] as? String == login,
      let search = data["search"] as? [String: Any],
      let nodes = search["nodes"] as? [[String: Any]],
      let info = search["pageInfo"] as? [String: Any],
      let more = info["hasNextPage"] as? Bool
    else { throw ProcessFailure.failed("GitHub couldn't read more pull requests.") }
    let next = more ? info["endCursor"] as? String : nil
    guard !more || (next != nil && next != cursor) else {
      throw ProcessFailure.failed("GitHub returned an invalid pagination cursor.")
    }
    let pulls = try nodes.map { node in
      var pr = try Self.decode(node)
      pr.reviewRequested = openSearch == "reviews"
      return pr
    }
    return (pulls, next)
  }

  /// One author's PRs merged into a repository since a day, newest first. Reads up to
  /// `limit`, 50 a page.
  public func mergedPullRequests(
    in repository: String, author: String, since: Date, limit: Int = 300
  ) async throws -> [PullRequest] {
    guard Self.isRepository(repository), !author.isEmpty, !author.contains(" ") else {
      throw ProcessFailure.failed("That isn't a repository GitHub can search.")
    }
    let day = since.formatted(.iso8601.year().month().day().dateSeparator(.dash))
    let search = "repo:\(repository) author:\(author) is:pr is:merged merged:>=\(day)"
    let query = """
      query($search: String!, $after: String) {
        rateLimit { limit remaining resetAt }
        search(query: $search, type: ISSUE, first: 50, after: $after) {
          nodes { ...PRFields }
          pageInfo { hasNextPage endCursor }
        }
      }
      \(Self.fields)
      """
    var pulls: [PullRequest] = []
    var cursor: String?
    repeat {
      var variables: [String: Any] = ["search": search]
      if let cursor { variables["after"] = cursor }
      let response = try await request(query: query, variables: variables)
      guard let data = response["data"] as? [String: Any],
        let page = data["search"] as? [String: Any],
        let nodes = page["nodes"] as? [[String: Any]],
        let info = page["pageInfo"] as? [String: Any]
      else { throw ProcessFailure.failed("GitHub couldn't list the merged pull requests.") }
      pulls += try nodes.filter { $0["id"] != nil }.map(Self.decode)
      let next = info["hasNextPage"] as? Bool == true ? info["endCursor"] as? String : nil
      guard next != cursor else { break }
      cursor = next
    } while cursor != nil && pulls.count < limit
    return pulls.sorted { ($0.mergedAt ?? $0.updatedAt) > ($1.mergedAt ?? $1.updatedAt) }
  }

  /// The paths each PR changed, by ID: the first 100 of each, 50 PRs a request.
  public func filePaths(of ids: [String]) async throws -> [String: [String]] {
    var result: [String: [String]] = [:]
    for chunk in stride(from: 0, to: ids.count, by: 50) {
      let batch = Array(ids[chunk..<min(chunk + 50, ids.count)])
      let response = try await request(
        query: """
          query($ids: [ID!]!) { rateLimit { limit remaining resetAt }
            nodes(ids: $ids) { ... on PullRequest { id files(first: 100) { nodes { path } } } } }
          """,
        variables: ["ids": batch], allowMissingNodes: true)
      guard let nodes = (response["data"] as? [String: Any])?["nodes"] as? [Any] else {
        throw ProcessFailure.failed("GitHub couldn't read the changed files.")
      }
      for case let node as [String: Any] in nodes {
        guard let id = node["id"] as? String else { continue }
        let files = (node["files"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        result[id] = files.compactMap { $0["path"] as? String }
      }
    }
    return result
  }

  /// Search pages of 50 cost one point each where 100 cost two, and most searches fit in one.
  /// Eight pages keep the cap at 400 PRs a search.
  static let searchPage = 50
  static let searchPages = 8

  /// The searches for open PRs: yours, those waiting on your review, and watched repositories.
  static func openSearches(_ selection: RepositorySelection) -> [(String, String)] {
    var searches = [
      ("mine", "is:pr is:open author:@me sort:updated-desc"),
      ("reviews", "is:pr is:open review-requested:@me sort:updated-desc"),
    ]
    if !selection.repositories.isEmpty {
      searches.append(("repos", "is:pr is:open \(selection.searchQuery) sort:updated-desc"))
    }
    return searches
  }

  /// What the open-PR searches find now, for one point: each PR's ID and last update. Nil
  /// when a search finds more PRs than one check can see, so only a full refresh will do.
  public func searchFingerprint(selection: RepositorySelection) async throws
    -> (login: String, fingerprint: SearchFingerprint)?
  {
    let searches = Self.openSearches(selection)
    let declarations = searches.indices.map { "$q\($0): String!" }.joined(separator: ", ")
    let fields = searches.indices.map {
      """
      s\($0): search(query: $q\($0), type: ISSUE, first: \(SearchFingerprint.pageSize)) {
        issueCount nodes { ... on PullRequest { id updatedAt } } }
      """
    }
    let query = """
      query(\(declarations)) {
        viewer { login }
        rateLimit { limit remaining resetAt }
        \(fields.joined(separator: "\n"))
      }
      """
    var variables: [String: Any] = [:]
    for (index, search) in searches.enumerated() { variables["q\(index)"] = search.1 }
    let response = try await request(query: query, variables: variables)
    guard let data = response["data"] as? [String: Any],
      let login = (data["viewer"] as? [String: Any])?["login"] as? String
    else { throw ProcessFailure.failed("GitHub returned an incomplete pull request check.") }
    var fingerprint = SearchFingerprint()
    for (index, search) in searches.enumerated() {
      guard let result = data["s\(index)"] as? [String: Any],
        result["issueCount"] is Int,
        let nodes = result["nodes"] as? [[String: Any]]
      else { throw ProcessFailure.failed("GitHub returned an incomplete pull request check.") }
      for node in nodes {
        guard let id = node["id"] as? String, let updatedAt = node["updatedAt"] as? String
        else { throw ProcessFailure.failed("GitHub returned an incomplete pull request check.") }
        fingerprint.add(id: id, updatedAt: updatedAt, search: search.0)
      }
    }
    return (login, fingerprint)
  }

  /// Re-reads known PRs by ID: one cheap request per 100 PRs, and no search index delay.
  /// PRs GitHub can no longer resolve (deleted, or access lost) are left out.
  public func pullRequests(ids: [String], login: String) async throws -> [PullRequest] {
    var result: [PullRequest] = []
    for chunk in stride(from: 0, to: ids.count, by: 100) {
      let batch = Array(ids[chunk..<min(chunk + 100, ids.count)])
      let response = try await request(
        query: """
          query($ids: [ID!]!) { viewer { login } rateLimit { limit remaining resetAt }
            nodes(ids: $ids) { ...PRFields } }
          \(Self.activeFields)
          """,
        variables: ["ids": batch], allowMissingNodes: true)
      guard let data = response["data"] as? [String: Any],
        (data["viewer"] as? [String: Any])?["login"] as? String == login,
        let nodes = data["nodes"] as? [Any]
      else { throw ProcessFailure.failed("GitHub could not refresh the active PRs.") }
      for case let node as [String: Any] in nodes { result.append(try Self.decode(node)) }
    }
    return result
  }

  private func request(
    query: String, variables: [String: Any], allowMissingNodes: Bool = false
  ) async throws -> [String: Any] {
    let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
    let output: Data
    if let transport {
      output = try await transport(body)
    } else {
      guard let gh = ProcessRunner.executable("gh") else {
        throw ProcessFailure.unavailable("GitHub CLI (gh)")
      }
      // GitHub's servers fail now and then (502, 503, 504) and answer a moment later. A read
      // tries once more; a write doesn't, since the first try may have gone through.
      let reads = !query.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("mutation")
      var attempt = 0
      while true {
        do {
          output = try await ProcessRunner.run(
            gh, arguments: ["api", "graphql", "--input", "-"], input: body)
          break
        } catch let ProcessFailure.failed(message) {
          guard Self.serverError(message) != nil else { throw ProcessFailure.failed(message) }
          if reads, attempt == 0 {
            attempt += 1
            try await Task.sleep(for: .seconds(1.5))
            continue
          }
          throw ProcessFailure.failed(Self.serverErrorMessage)
        }
      }
    }
    guard let json = try JSONSerialization.jsonObject(with: output) as? [String: Any] else {
      throw ProcessFailure.failed("GitHub returned an unreadable response.")
    }
    if let limit = (json["data"] as? [String: Any])?["rateLimit"] as? [String: Any],
      let remaining = limit["remaining"] as? Int,
      let reset = (limit["resetAt"] as? String).flatMap(Dates.parse)
    {
      budget = RateBudget(
        remaining: remaining, resetAt: reset, limit: limit["limit"] as? Int ?? 5000)
    }
    var errors = json["errors"] as? [[String: Any]] ?? []
    // A deleted PR or lost access shows up as a missing node; the rest of the batch is fine.
    if allowMissingNodes { errors.removeAll { $0["type"] as? String == "NOT_FOUND" } }
    if !errors.isEmpty {
      throw ProcessFailure.failed(
        errors.compactMap { $0["message"] as? String }.joined(separator: "\n"))
    }
    return json
  }

  /// What to say when GitHub's servers fail twice: that it's GitHub, not you, and what to do.
  /// The status stays out of it; it means nothing to most people.
  public static let serverErrorMessage =
    "GitHub isn't responding right now. Try again in a minute."

  /// The status of a GitHub server error in `gh`'s message, such as 502 in "gh: HTTP 502";
  /// nil for any other failure.
  static func serverError(_ message: String) -> Int? {
    guard let range = message.range(of: #"HTTP 5\d\d"#, options: .regularExpression) else {
      return nil
    }
    return Int(message[range].dropFirst(5))
  }

  public static func decode(_ row: [String: Any]) throws -> PullRequest {
    guard let id = row["id"] as? String, let number = row["number"] as? Int,
      let title = row["title"] as? String, let link = row["url"] as? String,
      let url = URL(string: link), url.scheme == "https", url.host == "github.com",
      let repo = (row["repository"] as? [String: Any])?["nameWithOwner"] as? String,
      let state = row["state"] as? String, let updated = row["updatedAt"] as? String,
      let updatedAt = Dates.parse(updated)
    else {
      throw ProcessFailure.failed(
        "GitHub returned an incomplete PR. Keeping the previous snapshot.")
    }
    let commits = (row["commits"] as? [String: Any])?["nodes"] as? [[String: Any]]
    let commit = commits?.last?["commit"] as? [String: Any]
    let rollup = commit?["statusCheckRollup"] as? [String: Any]
    let summary = checkSummary(rollup)
    let queue = row["mergeQueueEntry"] as? [String: Any]
    let autoMerge = row["autoMergeRequest"] as? [String: Any]
    // In the queue, merging started when it entered; otherwise `MergeTiming` stamps it.
    let mergingSince = (queue?["enqueuedAt"] as? String).flatMap(Dates.parse)
    let queueSummary = checkSummary(
      (queue?["headCommit"] as? [String: Any])?["statusCheckRollup"] as? [String: Any])
    return PullRequest(
      id: id, number: number, repository: repo, title: title, url: url, state: state,
      isDraft: row["isDraft"] as? Bool ?? false, reviewDecision: row["reviewDecision"] as? String,
      mergeable: row["mergeable"] as? String ?? "UNKNOWN",
      mergeStateStatus: row["mergeStateStatus"] as? String ?? "UNKNOWN",
      checks: rollup?["state"] as? String, checkSummary: summary,
      headOID: row["headRefOid"] as? String ?? "",
      autoMerge: autoMerge != nil,
      queuePosition: queue?["position"] as? Int, mergingSince: mergingSince,
      queueChecks: queueSummary,
      queueState: queue?["state"] as? String,
      updatedAt: updatedAt, mergedAt: (row["mergedAt"] as? String).flatMap(Dates.parse),
      author: (row["author"] as? [String: Any])?["login"] as? String,
      ownerAvatar: avatar(row["repository"]),
      createdAt: (row["createdAt"] as? String).flatMap(Dates.parse),
      previews: commit.flatMap(previews),
      headRefName: row["headRefName"] as? String, baseRefName: row["baseRefName"] as? String,
      authorAvatar: personAvatar((row["author"] as? [String: Any])?["avatarUrl"]),
      additions: row["additions"] as? Int, deletions: row["deletions"] as? Int,
      changedFiles: row["changedFiles"] as? Int,
      commitCount: (row["commits"] as? [String: Any])?["totalCount"] as? Int)
  }

  /// Check counts by state from a status check rollup; nil when it has no checks.
  static func checkSummary(_ rollup: [String: Any]?) -> CheckSummary? {
    let contexts = rollup?["contexts"] as? [String: Any]
    let counts = ["checkRunCountsByState", "statusContextCountsByState"].flatMap { key in
      (contexts?[key] as? [[String: Any]] ?? []).compactMap { entry -> (String, Int)? in
        guard let state = entry["state"] as? String, let count = entry["count"] as? Int else {
          return nil
        }
        return (state, count)
      }
    }
    let summary = CheckSummary(counts: counts)
    return summary.total > 0 ? summary : nil
  }

  /// Previews from a commit's `deployments` and `status`; nil when they weren't read.
  static func previews(_ commit: [String: Any]) -> [PreviewDeploy]? {
    guard let connection = commit["deployments"] as? [String: Any] else { return nil }
    let nodes = connection["nodes"] as? [[String: Any]] ?? []
    let contexts = (commit["status"] as? [String: Any])?["contexts"] as? [[String: Any]] ?? []
    return PreviewDeploy.from(
      nodes.compactMap { node in
        guard let environment = node["environment"] as? String else { return nil }
        let status = node["latestStatus"] as? [String: Any]
        return (
          environment, status?["state"] as? String, status?["environmentUrl"] as? String,
          (status?["createdAt"] as? String).flatMap(Dates.parse)
        )
      },
      statuses: contexts.compactMap { context in
        guard let name = context["context"] as? String, let state = context["state"] as? String
        else { return nil }
        return (
          name, state, context["description"] as? String,
          (context["createdAt"] as? String).flatMap(Dates.parse)
        )
      })
  }

  /// Only GitHub's own avatar host is accepted, so a response cannot point the app elsewhere.
  static func avatar(_ repository: Any?) -> URL? {
    let owner = (repository as? [String: Any])?["owner"] as? [String: Any]
    guard let link = owner?["avatarUrl"] as? String, let url = URL(string: link),
      url.scheme == "https", url.host == "avatars.githubusercontent.com"
    else { return nil }
    return url
  }

}

extension GitHubService {
  /// What the PR page shows, for about one point: description, reviews, files, the latest
  /// comments, and every check with its errors. Read when the page opens and while it stays open.
  /// `comments` is how many of the latest to read: a hundred, GitHub's most per request, when
  /// a page first opens, so the whole thread is usually at hand; ten on each refresh after.
  /// Both cost one point; the larger answer is only slower to download.
  public func details(of pr: PullRequest, comments: Int = 10) async throws -> PullRequestDetails {
    let query = """
      query($id: ID!) {
        rateLimit { limit remaining resetAt }
        node(id: $id) { ... on PullRequest {
          id author { login avatarUrl(size: 64) } baseRefName headRefName createdAt
          \(Self.actionStateFields)
          additions deletions changedFiles
          files(first: 100) { nodes { path additions deletions changeType } }
          reviewRequests(first: 10) { nodes { requestedReviewer {
            ... on User { login avatarUrl(size: 64) } ... on Team { name avatarUrl(size: 64) }
            ... on Bot { login avatarUrl(size: 64) } } } }
          latestReviews(first: 10) { nodes {
            author { login avatarUrl(size: 64) } state submittedAt bodyText url
            \(Self.reactions) } }
          comments(last: \(min(max(comments, 1), 100))) { totalCount pageInfo { hasPreviousPage startCursor } nodes {
            \(Self.commentFields) } }
          commits(last: 1) { totalCount nodes { commit {
            \(Self.deployments)
            statusCheckRollup { contexts(first: 100) {
            nodes {
              __typename
              ... on CheckRun {
                name databaseId status conclusion detailsUrl startedAt completedAt
                annotations(first: 10) { nodes { annotationLevel path message location { start { line } } } }
                checkSuite { workflowRun { databaseId workflow { name } } }
              }
              ... on StatusContext { context state targetUrl description }
            }
          } } } } }
        } }
      }
      """
    let response = try await request(query: query, variables: ["id": pr.id])
    guard let node = (response["data"] as? [String: Any])?["node"] as? [String: Any] else {
      throw ProcessFailure.failed("GitHub could not find this pull request.")
    }
    return try Self.decodeDetails(node)
  }

  static func decodeDetails(_ node: [String: Any], now: Date = Date()) throws -> PullRequestDetails
  {
    guard let id = node["id"] as? String else {
      throw ProcessFailure.failed("GitHub returned an incomplete pull request.")
    }
    func nodes(_ value: Any?) -> [[String: Any]] {
      (value as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
    }
    func login(_ value: Any?) -> String? { (value as? [String: Any])?["login"] as? String }
    func face(_ value: Any?) -> URL? { personAvatar((value as? [String: Any])?["avatarUrl"]) }
    let files = nodes(node["files"]).compactMap { file -> PullRequestDetails.FileChange? in
      guard let path = file["path"] as? String else { return nil }
      return .init(
        path: path, additions: file["additions"] as? Int ?? 0,
        deletions: file["deletions"] as? Int ?? 0,
        kind: PullRequestDetails.FileChange.kind(file["changeType"] as? String))
    }
    let requested = nodes(node["reviewRequests"]).compactMap {
      request -> PullRequestDetails.Reviewer? in
      let reviewer = request["requestedReviewer"] as? [String: Any]
      guard let name = (reviewer?["login"] ?? reviewer?["name"]) as? String else { return nil }
      return .init(name: name, avatar: face(reviewer))
    }
    let reviews = nodes(node["latestReviews"]).compactMap { review -> PullRequestDetails.Review? in
      guard let author = login(review["author"]), let state = review["state"] as? String else {
        return nil
      }
      return .init(
        author: author, avatar: face(review["author"]), state: state,
        submittedAt: (review["submittedAt"] as? String).flatMap(Dates.parse))
    }
    let comments = Self.comments(
      conversation: nodes(node["comments"]), reviews: nodes(node["latestReviews"]))
    let page = (node["comments"] as? [String: Any])?["pageInfo"] as? [String: Any]
    let olderCursor =
      page?["hasPreviousPage"] as? Bool == true
      ? page?["startCursor"] as? String : nil
    let commits = node["commits"] as? [String: Any]
    let commit = nodes(commits).last?["commit"] as? [String: Any]
    let contexts = ((commit?["statusCheckRollup"] as? [String: Any])?["contexts"])
    let checks = nodes(contexts).compactMap(Self.decodeCheck)
    return PullRequestDetails(
      id: id, author: login(node["author"]), authorAvatar: face(node["author"]),
      baseRefName: node["baseRefName"] as? String ?? "",
      headRefName: node["headRefName"] as? String ?? "",
      createdAt: (node["createdAt"] as? String).flatMap(Dates.parse),
      additions: node["additions"] as? Int ?? 0, deletions: node["deletions"] as? Int ?? 0,
      changedFiles: node["changedFiles"] as? Int ?? files.count, files: files,
      commitCount: commits?["totalCount"] as? Int ?? 0, requestedReviewers: requested,
      reviews: reviews,
      commentCount: (node["comments"] as? [String: Any])?["totalCount"] as? Int ?? 0,
      comments: comments, olderCommentsCursor: olderCursor, checks: checks,
      previews: commit.flatMap(previews) ?? [], actionState: actionState(node), fetchedAt: now)
  }

  /// The conversation's comments and each reviewer's latest note or verdict, merged by time.
  /// A review that only commented, with nothing to say, adds nothing.
  static func comments(conversation: [[String: Any]], reviews: [[String: Any]])
    -> [PullRequestDetails.Comment]
  {
    let said = conversation.compactMap { comment($0, date: "createdAt", verdict: nil) }
    let reviewed = reviews.compactMap { node -> PullRequestDetails.Comment? in
      guard let state = node["state"] as? String else { return nil }
      let verdict = ["APPROVED", "CHANGES_REQUESTED"].contains(state) ? state : nil
      guard let review = comment(node, date: "submittedAt", verdict: verdict),
        verdict != nil || !review.body.isEmpty
      else { return nil }
      return review
    }
    return PullRequestDetails.Comment.merge([], said + reviewed)
  }

  /// One comment or review from GitHub; nil without an author, or a comment with no text.
  private static func comment(_ node: [String: Any], date: String, verdict: String?)
    -> PullRequestDetails.Comment?
  {
    guard let user = node["author"] as? [String: Any], let login = user["login"] as? String
    else { return nil }
    let body = PullRequestDetails.Comment.tidy(node["bodyText"] as? String ?? "")
    guard verdict != nil || !body.isEmpty else { return nil }
    let reactions = (node["reactionGroups"] as? [[String: Any]] ?? []).compactMap {
      group -> PullRequestDetails.Comment.Reaction? in
      let count = (group["reactors"] as? [String: Any])?["totalCount"] as? Int ?? 0
      guard count > 0, let content = group["content"] as? String,
        let emoji = PullRequestDetails.Comment.Reaction.emoji(content)
      else { return nil }
      return .init(emoji: emoji, count: count)
    }
    return .init(
      author: login, avatar: personAvatar(user["avatarUrl"]), body: body,
      createdAt: (node[date] as? String).flatMap(Dates.parse), verdict: verdict,
      url: (node["url"] as? String).flatMap(URL.init(string:)), reactions: reactions)
  }

  /// The comments before `cursor`, twenty at a time, and where the ones before those start.
  public func olderComments(of pullRequestID: String, before cursor: String) async throws
    -> (comments: [PullRequestDetails.Comment], cursor: String?)
  {
    let response = try await request(
      query: """
        query($id: ID!, $cursor: String!) {
          rateLimit { limit remaining resetAt }
          node(id: $id) { ... on PullRequest {
            comments(last: 20, before: $cursor) {
              pageInfo { hasPreviousPage startCursor } nodes { \(Self.commentFields) } }
          } }
        }
        """, variables: ["id": pullRequestID, "cursor": cursor])
    let node = (response["data"] as? [String: Any])?["node"] as? [String: Any]
    let comments = node?["comments"] as? [String: Any]
    let page = comments?["pageInfo"] as? [String: Any]
    let nodes = comments?["nodes"] as? [[String: Any]] ?? []
    return (
      Self.comments(conversation: nodes, reviews: []),
      page?["hasPreviousPage"] as? Bool == true ? page?["startCursor"] as? String : nil
    )
  }

  /// What `actionState` reads from a PR.
  static let actionStateFields = """
    state isDraft headRefOid mergeStateStatus isMergeQueueEnabled
    viewerCanUpdate viewerCanEnableAutoMerge viewerCanDisableAutoMerge viewerCanMergeAsAdmin
    viewerCanClose
    autoMergeRequest { enabledAt } mergeQueueEntry { id } stack { id }
    repository { viewerPermission viewerDefaultMergeMethod }
    """

  /// What you can do to each PR, without reading their pages: a point per hundred PRs. PRs
  /// GitHub no longer finds are left out.
  public func actionStates(of ids: [String]) async throws -> [String: PRActionState] {
    var states: [String: PRActionState] = [:]
    for start in stride(from: 0, to: ids.count, by: 100) {
      let batch = Array(ids[start..<min(start + 100, ids.count)])
      let response = try await request(
        query: """
          query($ids: [ID!]!) {
            rateLimit { limit remaining resetAt }
            nodes(ids: $ids) { ... on PullRequest { id \(Self.actionStateFields) } }
          }
          """, variables: ["ids": batch], allowMissingNodes: true)
      let nodes = (response["data"] as? [String: Any])?["nodes"] as? [Any] ?? []
      for case let node as [String: Any] in nodes {
        if let id = node["id"] as? String, let state = Self.actionState(node) { states[id] = state }
      }
    }
    return states
  }

  /// What the page needs to offer its actions; nil when GitHub left the fields out.
  static func actionState(_ node: [String: Any]) -> PRActionState? {
    guard let state = node["state"] as? String, let draft = node["isDraft"] as? Bool,
      let head = node["headRefOid"] as? String
    else { return nil }
    let repository = node["repository"] as? [String: Any]
    let permission = repository?["viewerPermission"] as? String ?? ""
    return PRActionState(
      isOpen: state == "OPEN", isDraft: draft, headOID: head,
      canUpdate: node["viewerCanUpdate"] as? Bool ?? false,
      canPush: ["WRITE", "MAINTAIN", "ADMIN"].contains(permission),
      canEnableAutoMerge: node["viewerCanEnableAutoMerge"] as? Bool ?? false,
      canDisableAutoMerge: node["viewerCanDisableAutoMerge"] as? Bool ?? false,
      autoMergeOn: node["autoMergeRequest"] is [String: Any],
      inQueue: node["mergeQueueEntry"] is [String: Any],
      queueEnabled: node["isMergeQueueEnabled"] as? Bool ?? false,
      mergeStateStatus: node["mergeStateStatus"] as? String ?? "UNKNOWN",
      mergeMethod: repository?["viewerDefaultMergeMethod"] as? String ?? "MERGE",
      inStack: node["stack"] is [String: Any],
      canMergeAsAdmin: node["viewerCanMergeAsAdmin"] as? Bool ?? false,
      isMerged: state == "MERGED", canClose: node["viewerCanClose"] as? Bool ?? false)
  }

  /// Makes one of the changes a PR's page offers, as its button on GitHub does. Some merges go
  /// through REST's background merge instead (see `restMerge`). A revert answers with the
  /// number of the PR it opened.
  @discardableResult
  public func perform(_ action: PRAction, on pr: PullRequest, state: PRActionState) async throws
    -> Int?
  {
    if let (path, fields) = Self.restMerge(
      action, repository: pr.repository, number: pr.number, state: state)
    {
      if let restWrite {
        _ = try await restWrite("PUT", path)
      } else {
        guard let gh = ProcessRunner.executable("gh") else {
          throw ProcessFailure.unavailable("GitHub CLI (gh)")
        }
        // -F sends true as a boolean; the rest go as strings.
        let arguments = fields.flatMap { field in
          [field.value == "true" ? "-F" : "-f", "\(field.key)=\(field.value)"]
        }
        _ = try await ProcessRunner.run(
          gh, arguments: ["api", "--method", "PUT", path] + arguments)
      }
      return nil
    }
    let (query, variables) = action.mutation(pullRequestID: pr.id, state: state)
    let response = try await request(query: query, variables: variables)
    return Self.revertNumber(response)
  }

  /// The number of the PR a revert opened, from GitHub's answer.
  static func revertNumber(_ response: [String: Any]) -> Int? {
    let data = response["data"] as? [String: Any]
    let payload = data?["revertPullRequest"] as? [String: Any]
    return (payload?["revertPullRequest"] as? [String: Any])?["number"] as? Int
  }

  /// Adds a comment to a PR's conversation, as you.
  public func addComment(_ body: String, to pullRequestID: String) async throws {
    let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    _ = try await request(
      query: """
        mutation($id: ID!, $body: String!) {
          addComment(input: {subjectId: $id, body: $body}) { clientMutationId }
        }
        """, variables: ["id": pullRequestID, "body": text])
  }

  /// GitHub's background merge, for what its GraphQL calls turn down: a stacked PR's merge or
  /// queueing, where the PRs below it in the stack go with it, and an admin's merge past a
  /// merge queue. Its path, and fields that pin the commit you saw; nil for anything else.
  static func restMerge(
    _ action: PRAction, repository: String, number: Int, state: PRActionState
  ) -> (path: String, fields: [(key: String, value: String)])? {
    let pastQueue = action == .merge && state.queueEnabled
    let stacked = state.inStack && (action == .merge || action == .enqueue)
    guard pastQueue || stacked, isRepository(repository), number > 0 else { return nil }
    var fields: [(key: String, value: String)] = [("sha", state.headOID)]
    if action == .enqueue {
      fields.append(("merge_action", "merge_queue"))
    } else if pastQueue {
      fields += [("merge_action", "direct_merge"), ("bypass_rules", "true")]
    } else {
      fields.append(("merge_action", "default"))
    }
    if action == .merge { fields.append(("merge_method", state.mergeMethod.lowercased())) }
    return ("repos/\(repository)/pulls/\(number)/merge-async", fields)
  }

  /// A person's, team's, or bot's picture, from GitHub's own avatar host only.
  static func personAvatar(_ value: Any?) -> URL? {
    guard let link = value as? String, let url = URL(string: link), url.scheme == "https",
      url.host == "avatars.githubusercontent.com"
    else { return nil }
    return url
  }

  /// The changes in one page of a PR's files, by path, as unified diffs. GraphQL can't read
  /// them, so this is one REST request per 100 files, which spends no GraphQL points. Binary
  /// files and those too large for GitHub to show have no diff.
  public func patches(repository: String, number: Int, page: Int) async throws -> [String: String] {
    guard Self.isRepository(repository), number > 0, page > 0
    else { throw ProcessFailure.failed("That pull request can't be read.") }
    let path = "repos/\(repository)/pulls/\(number)/files?per_page=100&page=\(page)"
    let output: Data
    if let restTransport {
      output = try await restTransport(path)
    } else {
      guard let gh = ProcessRunner.executable("gh") else {
        throw ProcessFailure.unavailable("GitHub CLI (gh)")
      }
      output = try await ProcessRunner.run(gh, arguments: ["api", path])
    }
    guard let files = try JSONSerialization.jsonObject(with: output) as? [[String: Any]] else {
      throw ProcessFailure.failed("GitHub returned unreadable changes.")
    }
    var result: [String: String] = [:]
    for file in files {
      guard let name = file["filename"] as? String, let patch = file["patch"] as? String else {
        continue
      }
      result[name] = patch
    }
    return result
  }

  /// A GitHub Actions job's log, as plain text. One REST request, which spends no GraphQL
  /// points; read only when someone opens a failed check, since a log can run to megabytes.
  public func jobLog(repository: String, jobID: Int) async throws -> JobLog {
    guard Self.isRepository(repository), jobID > 0 else {
      throw ProcessFailure.failed("That check's log can't be read.")
    }
    let path = "repos/\(repository)/actions/jobs/\(jobID)/logs"
    let output: Data
    if let restTransport {
      output = try await restTransport(path)
    } else {
      guard let gh = ProcessRunner.executable("gh") else {
        throw ProcessFailure.unavailable("GitHub CLI (gh)")
      }
      // Logs carry the terminal's colour codes; gh refuses to pass them on without this.
      output = try await ProcessRunner.run(
        gh, arguments: ["api", path, "--allow-escape-sequences"])
    }
    return JobLog(raw: String(decoding: output, as: UTF8.self))
  }

  /// "owner/name" and nothing else, so it can't reach another endpoint inside a REST path.
  static func isRepository(_ repository: String) -> Bool {
    let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
    return parts.count == 2
      && parts.allSatisfy { part in
        !part.isEmpty && part != "." && part != ".."
          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
      }
  }

  /// Runs the failed jobs of each Actions run again, as "Re-run failed jobs" does on GitHub.
  /// One REST request per run, which spends no GraphQL points.
  public func rerunFailedJobs(repository: String, runIDs: [Int]) async throws {
    guard Self.isRepository(repository), !runIDs.isEmpty, runIDs.allSatisfy({ $0 > 0 }) else {
      throw ProcessFailure.failed("Those checks can't be run again.")
    }
    for id in runIDs {
      let path = "repos/\(repository)/actions/runs/\(id)/rerun-failed-jobs"
      if let restWrite {
        _ = try await restWrite("POST", path)
      } else {
        guard let gh = ProcessRunner.executable("gh") else {
          throw ProcessFailure.unavailable("GitHub CLI (gh)")
        }
        _ = try await ProcessRunner.run(gh, arguments: ["api", "--method", "POST", path])
      }
    }
  }

  /// A PR's checks, or its merge queue run's, for a preview while they run: about a point.
  public func checks(of pr: PullRequest, queue: Bool) async throws -> [Check] {
    let rollup = """
      statusCheckRollup { contexts(first: 100) { nodes {
        __typename
        ... on CheckRun {
          name databaseId status conclusion detailsUrl startedAt completedAt
          checkSuite { workflowRun { databaseId workflow { name } } }
        }
        ... on StatusContext { context state targetUrl description }
      } } }
      """
    let commit =
      queue
      ? "mergeQueueEntry { headCommit { \(rollup) } }"
      : "commits(last: 1) { nodes { commit { \(rollup) } } }"
    let response = try await request(
      query: """
        query($id: ID!) {
          rateLimit { limit remaining resetAt }
          node(id: $id) { ... on PullRequest { \(commit) } }
        }
        """,
      variables: ["id": pr.id])
    guard let node = (response["data"] as? [String: Any])?["node"] as? [String: Any] else {
      throw ProcessFailure.failed("GitHub could not find this pull request.")
    }
    let head =
      queue
      ? (node["mergeQueueEntry"] as? [String: Any])?["headCommit"] as? [String: Any]
      : (((node["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.last)?["commit"]
        as? [String: Any]
    let contexts = (head?["statusCheckRollup"] as? [String: Any])?["contexts"] as? [String: Any]
    let nodes = contexts?["nodes"] as? [[String: Any]] ?? []
    return Check.sorted(nodes.compactMap(Self.decodeCheck))
  }

  static func decodeCheck(_ node: [String: Any]) -> Check? {
    func link(_ value: Any?) -> URL? {
      guard let text = value as? String, let url = URL(string: text), url.scheme == "https"
      else { return nil }
      return url
    }
    if node["__typename"] as? String == "StatusContext" {
      guard let context = node["context"] as? String else { return nil }
      return Check(
        name: context, outcome: Check.outcome(state: node["state"] as? String),
        url: link(node["targetUrl"]), summary: node["description"] as? String)
    }
    guard let name = node["name"] as? String else { return nil }
    let annotations = ((node["annotations"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? [])
      .map { annotation in
        (
          level: annotation["annotationLevel"] as? String ?? "",
          path: annotation["path"] as? String ?? "",
          line: ((annotation["location"] as? [String: Any])?["start"] as? [String: Any])?["line"]
            as? Int,
          message: annotation["message"] as? String ?? ""
        )
      }
    let run = (node["checkSuite"] as? [String: Any])?["workflowRun"] as? [String: Any]
    let workflow = (run?["workflow"] as? [String: Any])?["name"] as? String
    return Check(
      name: name, workflow: workflow,
      outcome: Check.outcome(
        status: node["status"] as? String, conclusion: node["conclusion"] as? String),
      startedAt: (node["startedAt"] as? String).flatMap(Dates.parse),
      completedAt: (node["completedAt"] as? String).flatMap(Dates.parse),
      url: link(node["detailsUrl"]), runID: run?["databaseId"] as? Int,
      jobID: run == nil ? nil : node["databaseId"] as? Int,
      errors: Check.errors(annotations))
  }
}

public enum Dates {
  public static func parse(_ value: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
      ?? (try? Date.ISO8601FormatStyle().parse(value))
  }
}
