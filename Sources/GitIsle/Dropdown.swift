import SwiftUI

/// A dropdown drawn inside the island, in place of a native menu: native menus open outside
/// the island, in the system's own style, and take the pointer from it. The expanded island
/// draws the open one over its content, so a control inside a scroll view isn't clipped.
struct Dropdown {
  struct Item: Identifiable {
    let id: String
    var title: String
    var systemImage: String?
    /// One of the app's own glyphs, in place of a system image.
    var glyph: Glyph?
    /// A repository row: its owner's avatar, or the repository glyph until it loads, as the
    /// repository picker shows, in place of a glyph.
    var repository = false
    var avatar: URL?
    /// The glyph's colour, such as the state an action leads to; grey when nil.
    var tint: Color?
    /// A quiet value at the row's trailing edge, such as a count.
    var detail: String?
    var selected = false
    var enabled = true
    /// Acts only once held down, filling with its tint, for what can't be undone.
    var holdToConfirm = false
    /// Said on hover, such as why the row can't be chosen.
    var hint: String?
    let action: () -> Void
  }

  struct Section: Identifiable {
    let id: String
    var title: String?
    var items: [Item]
  }

  /// The control that opened it; the same control closes it again.
  let id: String
  /// The control's frame in the expanded island.
  let anchor: CGRect
  var sections: [Section]
  /// It fits its rows, up to this width; longer titles are cut in the middle.
  var maxWidth: CGFloat
  /// Lines the dropdown up with the control's trailing edge, for controls on the right.
  var trailing: Bool
  /// Opened by hovering, so it also closes once the pointer leaves the control and the list.
  var closesOnUnhover = false

  /// The expanded island's coordinate space, where anchors are measured.
  static let space = "dropdown"
  static let padding: CGFloat = 6
  static let headerHeight: CGFloat = 24
  static let dividerHeight: CGFloat = 9
  static let margin: CGFloat = 8

  /// Whether rows keep room for a checkmark: only when one shows a choice.
  var checkable: Bool { sections.contains { $0.items.contains(where: \.selected) } }

  var placement: Placement { Placement(anchor: anchor, trailing: trailing) }

  /// Where a dropdown opens in the island, from its control and its own size.
  struct Placement: Sendable {
    let anchor: CGRect
    let trailing: Bool

    /// Lined up with its control, and always inside the island.
    func x(width: CGFloat, in size: CGSize) -> CGFloat {
      let x = trailing ? anchor.maxX - width : anchor.minX
      return min(max(x, Dropdown.margin), size.width - width - Dropdown.margin)
    }

    /// Under its control, or over it when there's no room below.
    func y(height: CGFloat, in size: CGSize) -> CGFloat {
      let below = anchor.maxY + 6
      let above = anchor.minY - 6 - height
      return below + height > size.height - Dropdown.margin && above >= Dropdown.margin
        ? above : below
    }
  }
}

extension EnvironmentValues {
  /// The dropdown this control opens is open, so its label keeps its hover look, as a
  /// selected control does.
  @Entry var dropdownOpen = false
  /// Inside an open dropdown, whose rows' hints show though other hints wait for it to close.
  @Entry var inDropdown = false
}

/// A plain button that doesn't dim while pressed, for controls whose label shows their own
/// state, such as an open dropdown.
struct SteadyButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(Rectangle())
  }
}

/// Builds a dropdown button's label knowing whether its dropdown is open.
struct WhenOpen<Content: View>: View {
  @Environment(\.dropdownOpen) private var open
  @ViewBuilder let content: (Bool) -> Content

  var body: some View { content(open) }
}

/// A control that opens a dropdown inside the island; a second click closes it.
struct DropdownButton<Label: View>: View {
  let id: String
  var maxWidth: CGFloat = 260
  var trailing = false
  var opensOnHover = false
  let sections: () -> [Dropdown.Section]
  @ViewBuilder let label: Label
  @Environment(IslandStore.self) private var store
  @State private var frame: CGRect = .zero
  @State private var hovered = false

  var body: some View {
    Button {
      withAnimation(Motion.snappy) { store.dropdown = store.dropdown?.id == id ? nil : open() }
    } label: {
      label.environment(\.dropdownOpen, store.dropdown?.id == id)
    }
    // No dimming while pressed: the label goes straight from its hover look to its open look,
    // without flashing in between.
    .buttonStyle(SteadyButtonStyle())
    .onHover { if opensOnHover { hovered = $0 } }
    .task(id: hovered) {
      guard hovered else { return }
      do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
      guard store.expanded, store.dropdown == nil, frame != .zero else { return }
      withAnimation(Motion.snappy) { store.dropdown = open() }
    }
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named(Dropdown.space))
    } action: {
      frame = $0
      if store.pendingDropdown == id {
        store.pendingDropdown = nil
        store.dropdown = open()
      }
    }
  }

  private func open() -> Dropdown {
    Dropdown(
      id: id, anchor: frame, sections: sections(), maxWidth: maxWidth, trailing: trailing,
      closesOnUnhover: opensOnHover)
  }
}

/// The open dropdown: rows like the repository picker's, in sections.
struct DropdownMenu: View {
  let dropdown: Dropdown
  let close: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(dropdown.sections.enumerated()), id: \.element.id) { index, section in
        if index > 0 {
          Rectangle().fill(Palette.hairline).frame(height: 1)
            .padding(.vertical, (Dropdown.dividerHeight - 1) / 2)
        }
        if let title = section.title {
          Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.4))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: Dropdown.headerHeight, alignment: .bottomLeading)
        }
        ForEach(section.items) { item in
          PickerRow(
            selected: item.selected, checkable: dropdown.checkable,
            holdTint: item.holdToConfirm ? (item.tint ?? .white) : nil
          ) {
            if item.repository {
              RepoAvatar(url: item.avatar, size: 16).frame(width: 16)
            } else if let glyph = item.glyph {
              GlyphView(glyph: glyph, size: 13).foregroundStyle(item.tint ?? .white.opacity(0.6))
                .frame(width: 16)
            } else if let symbol = item.systemImage {
              Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6)).frame(width: 16)
            }
            Text(item.title).lineLimit(1).truncationMode(.middle)
              .frame(maxWidth: dropdown.maxWidth - 60, alignment: .leading)
            if let detail = item.detail {
              Spacer(minLength: 12)
              Text(detail).monospacedDigit().foregroundStyle(.white.opacity(0.4))
            }
          } action: {
            // A row that's off stays hoverable, for its hint, but does nothing.
            guard item.enabled else { return }
            close()
            item.action()
          }
          // Every row as wide as the widest, so highlights and checkmarks line up.
          .frame(maxWidth: .infinity)
          .opacity(item.enabled ? 1 : 0.4)
          .hint(item.hint ?? "")
        }
      }
    }
    .padding(Dropdown.padding)
    .environment(\.inDropdown, true)
    .fixedSize()
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.popover))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline)
    )
    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    .accessibilityElement(children: .contain)
  }
}
