import Foundation
import Testing

@testable import IslandCore

struct DiffTests {
  @Test func linesAreNumberedFromTheirHunks() {
    let patch = """
      @@ -52,3 +52,4 @@ func load() {
         let cache = shared
      -  return read(id)
      +  if let hit = cache[id] { return hit }
      +  return read(id)
       }
      @@ -90,2 +91,2 @@
      -old
      +new
      \\ No newline at end of file
      """
    let lines = Diff.lines(patch)
    #expect(
      lines.map(\.kind) == [
        .hunk, .context, .removed, .added, .added, .context, .hunk, .removed, .added,
      ])
    #expect(
      lines[1].oldNumber == 52 && lines[1].newNumber == 52
        && lines[1].text == "  let cache = shared")
    #expect(lines[2].oldNumber == 53 && lines[2].newNumber == nil)
    #expect(lines[3].newNumber == 53 && lines[4].newNumber == 54)
    #expect(lines[5].oldNumber == 54 && lines[5].newNumber == 55 && lines[5].text == "}")
    #expect(lines[7].oldNumber == 90 && lines[8].newNumber == 91)
  }

  @Test func aTrailingNewlineIsNotALine() {
    #expect(Diff.lines("@@ -1 +1 @@\n-a\n+b\n").map(\.kind) == [.hunk, .removed, .added])
    #expect(Diff.lines("").isEmpty)
  }

  @Test func fileChangesKnowTheirKindAndFolder() {
    typealias File = PullRequestDetails.FileChange
    #expect(File.kind("ADDED") == .added && File.kind("COPIED") == .added)
    #expect(File.kind("DELETED") == .removed && File.kind("RENAMED") == .renamed)
    #expect(File.kind("CHANGED") == .modified && File.kind(nil) == .modified)
    let file = File(path: "apps/web/lib/sandbox/exec.ts", additions: 1, deletions: 0)
    #expect(file.name == "exec.ts")
  }

  @Test func patchesComeFromOneRESTPagePerHundredFiles() async throws {
    let body = try JSONSerialization.data(withJSONObject: [
      ["filename": "a.swift", "patch": "@@ -1 +1 @@\n-a\n+b"],
      ["filename": "image.png"],
    ])
    let paths = Paths()
    let service = GitHubService(restTransport: { path in
      await paths.add(path)
      return body
    })
    let patches = try await service.patches(repository: "example/app", number: 12, page: 2)
    #expect(patches == ["a.swift": "@@ -1 +1 @@\n-a\n+b"])
    #expect(await paths.all == ["repos/example/app/pulls/12/files?per_page=100&page=2"])
    await #expect(throws: ProcessFailure.self) {
      try await service.patches(repository: "example/app?x=1", number: 12, page: 1)
    }
  }
}

struct RerunTests {
  @Test func rerunPostsEachRunsFailedJobs() async throws {
    let paths = Paths()
    let service = GitHubService(restWrite: { method, path in
      await paths.add("\(method) \(path)")
      return Data()
    })
    try await service.rerunFailedJobs(repository: "example/app", runIDs: [9, 41])
    #expect(
      await paths.all == [
        "POST repos/example/app/actions/runs/9/rerun-failed-jobs",
        "POST repos/example/app/actions/runs/41/rerun-failed-jobs",
      ])
    // Nothing that could reach another endpoint, and nothing to run, is sent.
    for repository in ["example/app/../x", "example", "../app", "example/app?x=1"] {
      await #expect(throws: ProcessFailure.self) {
        try await service.rerunFailedJobs(repository: repository, runIDs: [1])
      }
    }
    await #expect(throws: ProcessFailure.self) {
      try await service.rerunFailedJobs(repository: "example/app", runIDs: [])
    }
    #expect(await paths.all.count == 2)
  }
}

private actor Paths {
  var all: [String] = []
  func add(_ path: String) { all.append(path) }
}

struct FileTreeTests {
  private func file(_ path: String) -> PullRequestDetails.FileChange {
    .init(path: path, additions: 1, deletions: 0)
  }

  private func describe(_ rows: [FileTree.Row]) -> [String] {
    rows.map { row in
      let indent = String(repeating: "  ", count: row.depth)
      switch row.kind {
      case .folder(let name, _, let folded): return "\(indent)\(folded ? "▸" : "▾") \(name)/"
      case .file(let file): return "\(indent)\(file.name)"
      }
    }
  }

  @Test func foldersComeFirstAndSingleFolderChainsJoin() {
    let rows = FileTree.rows([
      file("README.md"),
      file("apps/omnia/app/chat/engine.ts"),
      file("apps/omnia/app/chat/recovery/held.ts"),
      file("apps/omnia/lib/sandbox/wake.ts"),
      file("apps/omnia/lib/sandbox/health.ts"),
    ])
    #expect(
      describe(rows) == [
        "▾ apps/omnia/",
        "  ▾ app/chat/",
        "    ▾ recovery/",
        "      held.ts",
        "    engine.ts",
        "  ▾ lib/sandbox/",
        "    wake.ts",
        "    health.ts",
        "README.md",
      ])
  }

  @Test func aFoldedFolderHidesWhatsInside() {
    let files = [file("apps/omnia/app/chat/engine.ts"), file("apps/omnia/lib/sandbox/wake.ts")]
    let rows = FileTree.rows(files, folded: ["apps/omnia/app/chat"])
    #expect(
      describe(rows) == ["▾ apps/omnia/", "  ▸ app/chat/", "  ▾ lib/sandbox/", "    wake.ts"])
  }
}

struct DiffViewsTests {
  private let lines = Diff.lines(
    """
    @@ -1,4 +1,4 @@
     let a = 1
    -let total = price * count
    -log(total)
    +let total = price * quantity
     done()
    +extra()
    """)

  @Test func splitPairsEachRemovedLineWithTheAddedLineAfterIt() {
    let rows = Diff.split(lines)
    #expect(rows.count == 6)
    #expect(rows[0].hunk == 0)
    #expect(rows[1].left == 1 && rows[1].right == 1)
    // "price * count" sits opposite "price * quantity"; "log(total)" has no new line.
    #expect(rows[2].left == 2 && rows[2].right == 4)
    #expect(rows[3].left == 3 && rows[3].right == nil)
    #expect(rows[4].left == 5 && rows[4].right == 5)
    #expect(rows[5].left == nil && rows[5].right == 6)
  }

  @Test func onlyTheWordsThatChangedAreMarked() {
    let marks = Diff.highlights(lines)
    #expect(marks[2]?.filter(\.changed).map(\.text) == ["count"])
    #expect(marks[4]?.filter(\.changed).map(\.text) == ["quantity"])
    #expect(marks[2]?.map(\.text).joined() == "let total = price * count")
    // Unpaired lines, and lines with almost nothing in common, stay wholly changed.
    #expect(marks[3] == nil && marks[6] == nil)
    #expect(Diff.words("alpha beta", "gamma delta") == nil)
    // Shared spaces and brackets don't make two lines similar.
    #expect(
      Diff.words("return try await loader.read(id)", "if let cached = await cache.x(id), !y {")
        == nil)
    #expect(Diff.words("entries[id]", "guard let entry = entries[id] else { return nil }") != nil)
  }
}
