import AppKit
import Darwin
import IslandCore
import SwiftUI
import UserNotifications

@main struct GitIsleApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @State private var store: IslandStore

  init() {
    let demo =
      CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--snapshot")
      || CommandLine.arguments.contains("--banner") || CommandLine.arguments.contains("--event")
      || CommandLine.arguments.contains("--story") || CommandLine.arguments.contains("--share-card")
      || CommandLine.arguments.contains("--share-cards")
      || CommandLine.arguments.contains("--share-cards-json")
      || CommandLine.arguments.contains("--showcase") || CommandLine.arguments.contains("--tour")
    let model = IslandStore(demo: demo)
    _store = State(initialValue: model)
    delegate.store = model
  }

  var body: some Scene {
    // GitIsle lives in the notch only; its menu is a right-click on the island.
    // SwiftUI needs a scene, and an empty settings scene shows nothing.
    Settings { EmptyView() }
  }

}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  /// Example data only: titles for the extra PRs a long share card shows.
  static let morePullRequestTitles = [
    "Retry webhooks with backoff", "Dark mode for the dashboard", "Trim the bundle by 40%",
    "Paginate the audit log", "Fix flaky login test", "Cache avatars on disk",
  ]

  var store: IslandStore?
  var island: IslandPanelController?
  private var settingsObserver: NSObjectProtocol?
  private var openSettingsObserver: NSObjectProtocol?

  /// The notification delegate must exist before launch finishes, so a click that launches
  /// GitIsle still reaches it and opens the PR.
  func applicationWillFinishLaunching(_ notification: Notification) {
    UNUserNotificationCenter.current().delegate = self
  }

  /// Clicking a notification brings GitIsle forward; it has no window to show.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    false
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    guard let store else { return }
    if CommandLine.arguments.contains("--diagnose") {
      Task { await diagnose(store: store) }
      return
    }
    let arguments = CommandLine.arguments
    // Snapshots open the island unless they show it closed; `--expanded` opens it anyway, for
    // example to show a banner in its activity row.
    if arguments.contains("--expanded")
      || (arguments.contains("--snapshot") && !arguments.contains("--collapsed")
        && !arguments.contains("--banner") && !arguments.contains("--event")
        && !arguments.contains("--story"))
    {
      store.expanded = true
    }
    if arguments.contains("--board") { store.activityLayout = .board }
    if arguments.contains("--tree") { store.activityLayout = .tree }
    // `--window day|week|all` picks the activity window, for captures.
    if let index = arguments.firstIndex(of: "--window"), arguments.count > index + 1,
      let window = ActivityWindow(rawValue: arguments[index + 1])
    {
      store.activityWindow = window
    }
    // `--display <id>` previews the island on another screen.
    if let index = arguments.firstIndex(of: "--display"), arguments.count > index + 1,
      let display = UInt32(arguments[index + 1])
    {
      store.update { $0.displayID = display }
    }
    if let index = arguments.firstIndex(of: "--states"), arguments.count > index + 1 {
      store.stateFilter = Set(
        arguments[index + 1].split(separator: ",").compactMap { PRGroup(rawValue: String($0)) })
    }
    if let index = arguments.firstIndex(of: "--repos"), arguments.count > index + 1, store.isDemo {
      store.repositoryFilter = Set(arguments[index + 1].split(separator: ",").map(String.init))
    }
    if store.isDemo, let index = arguments.firstIndex(of: "--activity-search"),
      arguments.count > index + 1
    {
      store.activitySearch = arguments[index + 1]
    }
    if arguments.contains("--repo-picker"), store.isDemo { store.repositoryPickerOpen = true }
    // `--fold <id>` folds the example stack whose bottom PR this is.
    if let index = arguments.firstIndex(of: "--fold"), arguments.count > index + 1, store.isDemo {
      store.toggleStack(arguments[index + 1])
    }
    // `--server-error` shows "Load more PRs" after GitHub's servers failed.
    if arguments.contains("--server-error"), store.isDemo { store.previewServerError() }
    // `--dropdown <id>` opens a dropdown once its control is laid out.
    if let index = arguments.firstIndex(of: "--dropdown"), arguments.count > index + 1,
      store.isDemo
    {
      store.pendingDropdown = arguments[index + 1]
    }
    // `--log <check>` opens an example check's log, by the name its row shows.
    if let index = arguments.firstIndex(of: "--log"), arguments.count > index + 1, store.isDemo {
      store.previewLog = arguments[index + 1]
    }
    // `--hover <id>` shows an example PR's row and card as hovered.
    if let index = arguments.firstIndex(of: "--hover"), arguments.count > index + 1, store.isDemo {
      store.previewHover = arguments[index + 1]
    }
    // `--share-card <id> <file>` writes an example PR's share card and quits.
    if let index = arguments.firstIndex(of: "--share-card"), arguments.count > index + 2,
      store.isDemo,
      let pr = store.github?.pullRequests.first(where: { $0.id == arguments[index + 1] })
    {
      let url = URL(fileURLWithPath: arguments[index + 2])
      Task {
        guard let png = await store.shareCard(for: pr) else { exit(1) }
        do {
          try png.write(to: url)
          print("Share card: \(url.path)")
          exit(0)
        } catch { exit(1) }
      }
      return
    }
    // `--share-cards-json <in.json> <out.png>` writes a card for the PRs a JSON file lists
    // (number, title, repository, additions, deletions, mergedAt), to try it on real work.
    if let index = arguments.firstIndex(of: "--share-cards-json"), arguments.count > index + 2 {
      struct Entry: Decodable {
        let number: Int
        let title: String
        let repository: String
        let additions: Int
        let deletions: Int
        let mergedAt: String?
        var author: String?
        var createdAt: String?
        var changedFiles: Int?
      }
      guard let data = FileManager.default.contents(atPath: arguments[index + 1]),
        let entries = try? JSONDecoder().decode([Entry].self, from: data)
      else { exit(1) }
      let prs = entries.map { entry in
        PullRequest(
          id: "\(entry.repository)#\(entry.number)", number: entry.number,
          repository: entry.repository, title: entry.title,
          url: URL(string: "https://github.com/\(entry.repository)/pull/\(entry.number)")!,
          state: "MERGED", mergedAt: entry.mergedAt.flatMap(Dates.parse),
          additions: entry.additions, deletions: entry.deletions)
      }
      let environment = ProcessInfo.processInfo.environment
      var images: [String: NSImage] = [:]
      if let path = environment["GITISLE_CARD_AVATAR"], let image = NSImage(contentsOfFile: path) {
        for pr in prs { images[pr.repository] = image }
      }
      // One entry renders the single PR's card, as sharing one PR does.
      if prs.count == 1, let entry = entries.first {
        var pr = prs[0]
        pr.author = entry.author
        pr.createdAt = entry.createdAt.flatMap(Dates.parse)
        let details = PullRequestDetails(
          id: pr.id, author: entry.author, createdAt: pr.createdAt, additions: entry.additions,
          deletions: entry.deletions, changedFiles: entry.changedFiles ?? 0)
        let single = ShareCard(
          pr: pr, details: details, repoImage: images.values.first,
          authorImage: environment["GITISLE_CARD_AUTHOR_AVATAR"].flatMap(
            NSImage.init(contentsOfFile:)))
        guard let png = single.png() else { exit(1) }
        try? png.write(to: URL(fileURLWithPath: arguments[index + 2]))
        exit(0)
      }
      let card = StackShareCard(
        pullRequests: prs, headline: environment["GITISLE_CARD_TITLE"],
        repoImage: images.values.first, author: environment["GITISLE_CARD_AUTHOR"],
        authorImage: environment["GITISLE_CARD_AUTHOR_AVATAR"].flatMap(
          NSImage.init(contentsOfFile:)),
        filesTouched: environment["GITISLE_CARD_FILES"].flatMap { Int($0) })
      guard let png = card.png() else { exit(1) }
      do {
        try png.write(to: URL(fileURLWithPath: arguments[index + 2]))
        exit(0)
      } catch { exit(1) }
    }
    // `--share-cards <id,id,…> <file>` writes several example PRs' card and quits.
    if let index = arguments.firstIndex(of: "--share-cards"), arguments.count > index + 2,
      store.isDemo
    {
      let ids = arguments[index + 1].split(separator: ",").map(String.init)
      // Example data has one merged PR; the card shows merged ones, so these merge in turn.
      let prs = ids.enumerated().compactMap { offset, id -> PullRequest? in
        guard var pr = store.github?.pullRequests.first(where: { $0.id == id }) else { return nil }
        // A repeated example stands in for another PR, so a card can show more than six.
        if ids.prefix(offset).contains(id) {
          pr.id = "\(id)-\(offset)"
          pr.number += 20 + offset
          pr.title = Self.morePullRequestTitles[offset % Self.morePullRequestTitles.count]
        }
        pr.state = "MERGED"
        pr.mergedAt = Date().addingTimeInterval(-Double(ids.count - offset) * 86_400)
        return pr
      }
      let url = URL(fileURLWithPath: arguments[index + 2])
      let environment = ProcessInfo.processInfo.environment
      let card = StackShareCard(pullRequests: prs, headline: environment["GITISLE_CARD_TITLE"])
      guard let png = card.png() else { exit(1) }
      do {
        try png.write(to: url)
        print("Share card: \(url.path)")
        exit(0)
      } catch { exit(1) }
    }
    // `--share <id> [several] [card]` opens an example PR's share page: its card, or the
    // picker of merged PRs, or their card.
    if let index = arguments.firstIndex(of: "--share"), arguments.count > index + 1, store.isDemo,
      let pr = store.github?.pullRequests.first(where: { $0.id == arguments[index + 1] })
    {
      store.startSharing(pr, several: arguments.contains("several"))
      if arguments.contains("card") {
        Task {
          try? await Task.sleep(for: .milliseconds(300))
          store.sharing?.picked.formUnion(
            store.sharing?.candidates?.prefix(5).map(\.id) ?? [])
          store.sharing?.title = ProcessInfo.processInfo.environment["GITISLE_CARD_TITLE"] ?? ""
          store.shareNext()
        }
      }
    }
    // `--details <id>` opens an example PR's page, for example `--details demo2`.
    if let index = arguments.firstIndex(of: "--details"), arguments.count > index + 1, store.isDemo,
      let pr = store.github?.pullRequests.first(where: { $0.id == arguments[index + 1] })
    {
      store.openDetails(pr)
      // `--file <path>` opens one of its files to the diff.
      if let file = arguments.firstIndex(of: "--file"), arguments.count > file + 1 {
        store.openFile(arguments[file + 1])
      }
    }
    // `--banner` previews two changes at once: the merge, then a failure in its turn.
    if arguments.contains("--banner"),
      let pr = store.github?.pullRequests.first(where: {
        $0.state == "MERGED"
      })
    {
      store.showEvent(
        IslandEvent(
          id: "demo-banner", title: "\(pr.repository) #\(pr.number) · Merged", detail: pr.title,
          url: pr.url, occurredAt: Date(), kind: .merged, repository: pr.repository))
      store.previewEvent(.failed)
    }
    if arguments.contains("--update"), store.isDemo { store.updater.preview() }
    // `--story <kind>` is one PR's life for the website: the banner, with the live bar only
    // while that PR merges.
    if let index = arguments.firstIndex(of: "--story"), arguments.count > index + 1,
      let kind = PRStatus(rawValue: arguments[index + 1])
    {
      store.previewStory(kind)
    }
    // `--event <kind>` previews one announcement's banner, for example `--event draft`.
    if let index = arguments.firstIndex(of: "--event"), arguments.count > index + 1,
      let kind = PRStatus(rawValue: arguments[index + 1])
    {
      store.previewEvent(kind)
    }
    if arguments.contains("--showcase") { store.runShowcase() }
    // `--tour` plays every state of the island; `--tour pages` plays a PR's page, and
    // `--tour activity` the banners, the inbox and a checks preview.
    if let index = arguments.firstIndex(of: "--tour") {
      if arguments.count > index + 1, arguments[index + 1] == "pages" {
        store.runPagesTour()
      } else if arguments.count > index + 1, arguments[index + 1] == "activity" {
        store.runActivityTour()
      } else {
        store.runTour()
      }
    }
    island = IslandPanelController(store: store)
    settingsObserver = NotificationCenter.default.addObserver(
      forName: .islandSettingsChanged, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.island?.reposition() }
    }
    openSettingsObserver = NotificationCenter.default.addObserver(
      forName: .islandOpenSettings, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.store?.openSettings() }
    }
    if arguments.contains("--settings") { store.openSettings() }
    // New installs start with setup; `--onboarding [step]` previews it.
    if !store.isDemo && !store.settings.onboardingCompleted {
      store.startOnboarding()
    } else if !store.isDemo {
      // After an update, what's new since the version last seen, once.
      store.startWhatsNewIfUnseen()
    }
    // `--whats-new [page]` shows this release's notes, at a page from 1.
    if let index = arguments.firstIndex(of: "--whats-new") {
      store.startWhatsNewIfUnseen(force: true)
      if arguments.count > index + 1, let page = Int(arguments[index + 1]) {
        let count = store.whatsNew?.pages.count ?? 1
        store.whatsNew?.index = max(0, min(page - 1, count - 1))
      }
    }
    if let index = arguments.firstIndex(of: "--onboarding") {
      store.startOnboarding()
      if arguments.count > index + 1, let step = OnboardingStep(name: arguments[index + 1]) {
        store.onboardingStep = step
      }
    }
    store.start()
    if let position = CommandLine.arguments.firstIndex(of: "--snapshot"),
      CommandLine.arguments.count > position + 1
    {
      let url = URL(fileURLWithPath: CommandLine.arguments[position + 1])
      Task {
        try? await Task.sleep(for: .seconds(1))
        do {
          try island?.capture(to: url)
          print("Snapshot: \(url.path)")
          exit(0)
        } catch {
          print(error.localizedDescription)
          exit(1)
        }
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) { store?.stop() }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let link = response.notification.request.content.userInfo["url"] as? String,
      let url = URL(string: link), url.scheme == "https", url.host == "github.com"
    {
      Task { @MainActor in NSWorkspace.shared.open(url) }
    }
    completionHandler()
  }

  private func diagnose(store: IslandStore) async {
    await store.refreshGitHub()
    let report: [String: Any] = [
      "githubConnected": store.githubError == nil && store.github != nil,
      "pullRequests": store.openPRs.count,
      "pullRequestsWithCheckCounts": store.openPRs.count { $0.checkSummary != nil },
      "errors": [store.githubError].compactMap { $0 },
    ]
    if let data = try? JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    {
      print(String(decoding: data, as: UTF8.self))
    }
    exit(store.githubError == nil ? 0 : 1)
  }
}
