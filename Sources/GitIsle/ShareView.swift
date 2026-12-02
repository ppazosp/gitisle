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

  var linksText: String {
    pickedPullRequests.map { "\($0.title) #\($0.number) \($0.url.absoluteString)" }
      .joined(separator: "\n")
  }

  var linksHTML: String {
    func escape(_ text: String) -> String {
      text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
    }
    let items = pickedPullRequests.map {
      "<li><a href=\"\($0.url.absoluteString)\">\(escape($0.title)) #\($0.number)</a></li>"
    }
    return "<ul>\(items.joined())</ul>"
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

  var body: some View {
    Group {
      if let session = store.sharing {
        if session.step == .pick {
          SharePicker(store: store, session: session)
        } else {
          ShareCardPage(store: store, session: session)
        }
      }
    }
    .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 10)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .onAppear { contentHeight = PRDetailsView.fillsIsland }
  }
}

/// The repository's merged PRs, to tick the ones the card is about.
private struct SharePicker: View {
  let store: IslandStore
  let session: ShareSession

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
        ShareButtonLabel(title: allPicked ? "Pick none" : "Pick all \(visible.count)") {
          withAnimation(Motion.snappy) {
            if allPicked {
              store.sharing?.picked.subtract(visible.map(\.id))
            } else {
              store.sharing?.picked.formUnion(visible.map(\.id))
            }
          }
        }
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
              LazyVStack(spacing: 2) {
                ForEach(visible) { pr in
                  PickRow(
                    pr: pr, picked: session.picked.contains(pr.id),
                    isAnchor: pr.id == session.anchor.id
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
          }
        } else if let error = session.error {
          Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .frame(maxHeight: .infinity)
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
        ShareButtonLabel(title: "Next", systemImage: "chevron.right", primary: true) {
          store.shareNext()
        }
        .disabled(picked.isEmpty)
      }
      .font(.system(size: 12))
    }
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
  let isAnchor: Bool
  let toggle: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: toggle) {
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
          .padding(.leading, 6)
        PRRowFace(pr: pr, hovered: hovered) {
          HStack(spacing: 8) {
            if isAnchor {
              Text("this PR").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.merged)
            }
            (Text("+\(pr.additions ?? 0)").foregroundStyle(Palette.open)
              + Text(" −\(pr.deletions ?? 0)").foregroundStyle(Palette.failed))
              .font(.system(size: 11.5, design: .monospaced))
          }
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
    .accessibilityAddTraits(picked ? .isSelected : [])
  }
}

/// The card as it will be shared, with a title box for several PRs, and what to do with it.
private struct ShareCardPage: View {
  let store: IslandStore
  let session: ShareSession

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if session.several {
        ShareTextField(
          placeholder: "Title, such as “MCP Overhaul”",
          text: Binding(
            get: { store.sharing?.title ?? "" }, set: { store.sharing?.title = $0 }),
          systemImage: "character.cursor.ibeam")
      }
      GeometryReader { proxy in
        let scale = min(
          proxy.size.width / IslandCard.size.width, proxy.size.height / IslandCard.size.height)
        Group {
          if let card = store.shareCardView() {
            card
              .frame(width: IslandCard.size.width, height: IslandCard.size.height)
              .scaleEffect(scale, anchor: .topLeading)
              .frame(
                width: IslandCard.size.width * scale, height: IslandCard.size.height * scale,
                alignment: .topLeading
              )
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          } else if let error = session.error {
            Text(error).font(.system(size: 12.5)).foregroundStyle(Palette.attention)
          } else {
            ProgressView().controlSize(.small)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(minHeight: 200)
      HStack(spacing: 8) {
        Text(
          session.several
            ? "Copy puts the card and the \(session.pickedPullRequests.count) links on the clipboard."
            : "Copy puts the card and the link on the clipboard."
        )
        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
        Spacer(minLength: 8)
        ShareButtonLabel(title: "Save…") { store.saveShare() }
        ShareButtonLabel(title: session.several ? "Copy links" : "Copy link") {
          store.copyShare(linksOnly: true)
        }
        ShareButtonLabel(title: "Copy", systemImage: "doc.on.doc", primary: true) {
          store.copyShare()
        }
      }
      .disabled(store.shareCardView() == nil)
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

/// A capsule button for the share page; the primary one is filled.
private struct ShareButtonLabel: View {
  let title: String
  var systemImage: String?
  var primary = false
  let action: () -> Void
  @State private var hovered = false
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(title)
        if let systemImage {
          Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(primary ? .black : .white.opacity(0.85))
      .padding(.horizontal, 12)
      .frame(height: 26)
      .background(
        Capsule().fill(
          primary
            ? .white.opacity(hovered ? 1 : 0.9)
            : .white.opacity(hovered ? 0.12 : 0.07))
      )
      .contentShape(Capsule())
      .opacity(enabled ? 1 : 0.4)
    }
    .buttonStyle(.plain)
    .smoothHover($hovered)
  }
}
