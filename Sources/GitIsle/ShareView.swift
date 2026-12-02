import AppKit
import IslandCore
import SwiftUI

/// Making a share card: for one PR, its card; for several, a pick of the repository's merged
/// PRs first, then their card under your title.
struct ShareSession {
  enum Step { case pick, card }

  /// The PR sharing started from.
  let anchor: PullRequest
  let several: Bool
  var step: Step
  /// Picked PRs, by ID; the PR sharing started from starts picked when it merged.
  var picked: Set<String>
  var title = ""
  var search = ""
  /// How many days back the picker lists merges.
  var days = 30
  /// The repository's merged PRs in the window; nil while they load.
  var candidates: [PullRequest]?
  /// The paths each PR changed, by ID, so the card counts each file once.
  var files: [String: [String]] = [:]
  var error: String?
  var repoImage: NSImage?
  var authorImage: NSImage?
  /// Whether the last step went on to the card or back to the picker, so the pages slide the
  /// way you went.
  var forward = true

  init(anchor: PullRequest, several: Bool) {
    self.anchor = anchor
    self.several = several
    step = several ? .pick : .card
    picked = anchor.mergedAt != nil ? [anchor.id] : []
  }

  /// The candidates the search matches, by title or number.
  var visible: [PullRequest] {
    let query = search.trimmingCharacters(in: .whitespaces).lowercased()
    let all = candidates ?? []
    guard !query.isEmpty else { return all }
    let number = query.hasPrefix("#") ? String(query.dropFirst()) : query
    return all.filter { $0.title.lowercased().contains(query) || "\($0.number)" == number }
  }

  /// What the card is about: the picked PRs, newest first, or the one PR.
  var pickedPullRequests: [PullRequest] {
    guard several else { return [anchor] }
    return (candidates ?? [anchor]).filter { picked.contains($0.id) }
  }

  /// Different files the picked PRs touch. A PR's list stops at 100 files, so a bigger PR
  /// counts at least its own total.
  var filesTouched: Int? {
    let pulls = pickedPullRequests
    let paths = Set(pulls.flatMap { files[$0.id] ?? [] })
    let largest = pulls.compactMap(\.changedFiles).max() ?? 0
    let count = max(paths.count, largest)
    return count > 0 ? count : nil
  }

  var fileName: String {
    let name = anchor.repository.split(separator: "/").last.map(String.init) ?? "pr"
    guard several else { return "\(name)-\(anchor.number).png" }
    let title = title.trimmingCharacters(in: .whitespaces)
    return title.isEmpty ? "\(name)-\(pickedPullRequests.count)-prs.png" : "\(title).png"
  }

  /// The page's heading.
  var heading: String {
    if !several { return "Share #\(anchor.number)" }
    if step == .pick { return "Pick merged PRs" }
    let count = pickedPullRequests.count
    return "Share \(count) merged \(count == 1 ? "PR" : "PRs")"
  }
}

/// The share page, in place of the page it was opened from.
struct ShareView: View {
  @Bindable var store: IslandStore
  @Binding var contentHeight: CGFloat

  static let padding = EdgeInsets(top: 12, leading: 28, bottom: 10, trailing: 28)

  /// Both steps' height, so going from the picker to the card and back doesn't resize the
  /// island: as tall as it allows, up to about eight rows of PRs.
  static func stepHeight(_ limit: CGFloat) -> CGFloat {
    min(474, max(260, limit - padding.top - padding.bottom))
  }

  var body: some View {
    ZStack(alignment: .top) {
      if let session = store.sharing {
        // Each step slides a little the way you went and fades, while the island resizes to
        // the new one.
        let slide = AnyTransition.asymmetric(
          insertion: .offset(x: session.forward ? 28 : -28).combined(with: .opacity),
          removal: .offset(x: session.forward ? -28 : 28).combined(with: .opacity))
        if session.step == .pick {
          SharePicker(store: store, session: session).transition(slide)
        } else {
          ShareCardPage(store: store, session: session).transition(slide)
        }
      }
    }
    // Its own height, not the island's: measured inside the island's old height, a step
    // would size the island to that.
    .fixedSize(horizontal: false, vertical: true)
    .padding(Self.padding)
    // As tall as the step, so the island fits it instead of opening to its limit.
    .onGeometryChange(for: CGFloat.self) {
      $0.size.height
    } action: {
      contentHeight = $0
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .clipped()
  }
}

/// The repository's merged PRs, to tick the ones the card is about.
private struct SharePicker: View {
  let store: IslandStore
  let session: ShareSession
  @Environment(\.activityHeightLimit) private var heightLimit

  var body: some View {
    let visible = session.visible
    let allPicked = !visible.isEmpty && visible.allSatisfy { session.picked.contains($0.id) }
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ShareTextField(
          placeholder: "Search titles or #123", text: binding(\.search),
          systemImage: "magnifyingglass"
        )
        .frame(maxWidth: 240)
        Spacer(minLength: 8)
        PillPicker(
          options: [(7, "7d"), (30, "30d"), (90, "90d")],
          selection: Binding(
            get: { session.days },
            set: { days in
              store.sharing?.days = days
              Task { await store.loadShareCandidates() }
            }), fontSize: 11
        )
        .hint("Merged in the last")
        Button(allPicked ? "Pick none" : "Pick all \(visible.count)") {
          withAnimation(Motion.snappy) {
            if allPicked {
              store.sharing?.picked.subtract(
                visible.map(\.id).filter { $0 != session.anchor.id })
            } else {
              store.sharing?.picked.formUnion(visible.map(\.id))
            }
          }
        }
        .buttonStyle(IslandButtonStyle(prominent: false))
        .disabled(visible.isEmpty)
      }
      Group {
        if let candidates = session.candidates {
          if visible.isEmpty {
            Text(candidates.isEmpty ? "Nothing merged in this time." : "No PR matches.")
              .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.45))
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            ScrollView {
              VStack(spacing: 2) {
                ForEach(visible) { pr in
                  PickRow(
                    pr: pr, picked: session.picked.contains(pr.id),
                    locked: pr.id == session.anchor.id
                  ) {
                    withAnimation(Motion.snappy) {
                      if store.sharing?.picked.contains(pr.id) == true {
                        store.sharing?.picked.remove(pr.id)
                      } else {
                        store.sharing?.picked.insert(pr.id)
                      }
                    }
                  }
                }
              }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
          }
        } else if let error = session.error {
          Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ProgressView().controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      HStack(spacing: 8) {
        let picked = session.pickedPullRequests
        let added = picked.compactMap(\.additions).reduce(0, +)
        let removed = picked.compactMap(\.deletions).reduce(0, +)
        Text("\(picked.count) picked").foregroundStyle(.white.opacity(0.55))
        if !picked.isEmpty {
          (Text("+\(ShareCard.count(added))").foregroundStyle(Palette.open)
            + Text(" −\(ShareCard.count(removed))").foregroundStyle(Palette.failed))
            .font(.system(size: 12, design: .monospaced))
        }
        Spacer()
        Button("Next") {
          store.shareNext()
        }
        .buttonStyle(IslandButtonStyle(prominent: true))
        .disabled(picked.isEmpty)
      }
      .font(.system(size: 12))
    }
    // The list takes what the search and the totals leave, the same whatever it holds or
    // while it loads, so the island doesn't shrink and grow as rows arrive.
    .frame(height: ShareView.stepHeight(heightLimit), alignment: .top)
  }

  private func binding(_ path: WritableKeyPath<ShareSession, String>) -> Binding<String> {
    Binding(
      get: { store.sharing?[keyPath: path] ?? "" },
      set: { store.sharing?[keyPath: path] = $0 })
  }
}

/// A PR in the picker: a box to tick, then the row Activity shows, with its size.
private struct PickRow: View {
  let pr: PullRequest
  let picked: Bool
  /// The PR sharing started from: always picked, so it can't be unticked.
  let locked: Bool
  let toggle: () -> Void
  @State private var hovered = false

  var body: some View {
    Button {
      if !locked { toggle() }
    } label: {
      HStack(spacing: 4) {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(picked ? Palette.merged : .clear)
          .strokeBorder(picked ? Palette.merged : .white.opacity(0.3), lineWidth: 1.5)
          .frame(width: 15, height: 15)
          .overlay {
            if picked {
              Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
            }
          }
          // Fainter when it can't be unticked.
          .opacity(locked ? 0.5 : 1)
          .padding(.leading, 6)
        PRRowFace(pr: pr, hovered: hovered && !locked) {
          (Text("+\(pr.additions ?? 0)").foregroundStyle(Palette.open)
            + Text(" −\(pr.deletions ?? 0)").foregroundStyle(Palette.failed))
            .font(.system(size: 11.5, design: .monospaced))
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .hint(locked ? "The PR you're sharing from is always on the card" : "")
    .accessibilityAddTraits(picked ? .isSelected : [])
  }
}

/// The card as it will be shared, with a title box for several PRs, and what to do with it.
private struct ShareCardPage: View {
  let store: IslandStore
  let session: ShareSession
  @Environment(\.activityHeightLimit) private var heightLimit
  /// What was just done with the card, "Copied" or "Saved", shown on its button for a moment.
  @State private var done: String?
  /// The card flashes, as a camera's shutter, when it's copied or saved.
  @State private var flashing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// The room the preview may take: the step's height less the row of title and buttons.
  private var previewLimit: CGFloat { ShareView.stepHeight(heightLimit) - 28 - 10 }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      // As wide as the page and as tall as the card is for that width, smaller only when the
      // island can't fit it.
      Color.clear
        .aspectRatio(IslandCard.size.width / IslandCard.size.height, contentMode: .fit)
        // Narrower when the island can't fit its height, so the whole card always shows.
        .frame(maxWidth: previewLimit * IslandCard.size.width / IslandCard.size.height)
        .overlay {
          GeometryReader { proxy in
            let scale = proxy.size.width / IslandCard.size.width
            if let card = store.shareCardView() {
              card
                .frame(width: IslandCard.size.width, height: IslandCard.size.height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if let error = session.error {
              Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
              ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
        .overlay {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.white.opacity(flashing ? 0.45 : 0))
            .allowsHitTesting(false)
        }
        .scaleEffect(flashing && !reduceMotion ? 0.975 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      // The title beside the buttons, where the eye goes after the card, not above it.
      HStack(spacing: 8) {
        if session.several {
          ShareTextField(
            placeholder: "Title, such as “MCP Overhaul”",
            text: Binding(
              get: { store.sharing?.title ?? "" }, set: { store.sharing?.title = $0 }),
            systemImage: "character.cursor.ibeam")
        } else {
          Spacer()
        }
        Button(done == "Saved" ? "Saved" : "Save") {
          if store.saveShare() { acted("Saved") }
        }
        .buttonStyle(IslandButtonStyle(prominent: false))
        Button(done == "Copied" ? "Copied" : "Copy") {
          if store.copyShare() { acted("Copied") }
        }
        .buttonStyle(IslandButtonStyle(prominent: true))
      }
      .animation(Motion.snappy, value: done)
      .disabled(store.shareCardView() == nil)
    }
    // As tall as the picker, so going between them doesn't resize the island.
    .frame(height: ShareView.stepHeight(heightLimit), alignment: .top)
  }

  /// The card flashes and the button says what happened, then both settle back.
  private func acted(_ word: String) {
    withAnimation(.easeOut(duration: 0.08)) {
      flashing = true
      done = word
    }
    Task {
      try? await Task.sleep(for: .milliseconds(90))
      withAnimation(.easeOut(duration: 0.4)) { flashing = false }
      try? await Task.sleep(for: .seconds(1.5))
      if done == word { done = nil }
    }
  }
}

/// A one-line text box in the island's style.
private struct ShareTextField: View {
  let placeholder: String
  @Binding var text: String
  let systemImage: String
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: systemImage).font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.45))
      TextField(placeholder, text: $text)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .focused($focused)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.45))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 28)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(.white.opacity(focused ? 0.1 : 0.06))
    )
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }
}
