import AppKit
import SwiftUI

/// A scroll view with the island's own scroll bar: a thin rounded thumb at the content's right
/// edge that shows while you scroll, widens under the pointer, and drags to scroll. It fades
/// out a moment after scrolling stops, as macOS's own does, in the island's greys.
struct IslandScroll<Content: View>: View {
  @ViewBuilder let content: Content
  @State private var model = ScrollBarModel()

  var body: some View {
    ScrollView {
      content.background(ScrollProbe(model: model))
    }
    .scrollIndicators(.never)
    .overlay(alignment: .trailing) { ScrollBar(model: model) }
  }
}

/// Where a scroll view is: what it shows of its content, and a way to move it.
@MainActor @Observable final class ScrollBarModel {
  var offset: CGFloat = 0
  var content: CGFloat = 0
  var viewport: CGFloat = 0
  /// Counts scrolls by hand: a trackpad or wheel, not layout. The bar shows only for these.
  var userScrolls = 0
  @ObservationIgnored weak var scrollView: NSScrollView?

  var scrollable: Bool { content > viewport + 1 && viewport > 0 }

  func read() {
    guard let scrollView, let document = scrollView.documentView else { return }
    let visible = scrollView.documentVisibleRect
    let height = document.frame.height
    let top = document.isFlipped ? visible.minY : height - visible.maxY
    if abs(offset - top) > 0.5 { offset = top }
    if abs(content - height) > 0.5 { content = height }
    if abs(viewport - visible.height) > 0.5 { viewport = visible.height }
  }

  func scroll(to top: CGFloat) {
    guard let scrollView, let document = scrollView.documentView else { return }
    let clamped = min(max(0, top), max(0, content - viewport))
    let y = document.isFlipped ? clamped : document.frame.height - viewport - clamped
    scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.minX, y: y))
    scrollView.reflectScrolledClipView(scrollView.contentView)
    read()
  }
}

/// Finds the scroll view it sits in and keeps the model up to date as it scrolls or resizes.
private struct ScrollProbe: NSViewRepresentable {
  let model: ScrollBarModel

  func makeNSView(context: Context) -> ProbeView { ProbeView(model: model) }
  func updateNSView(_ view: ProbeView, context: Context) { view.attach() }

  final class ProbeView: NSView {
    let model: ScrollBarModel
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(model: ScrollBarModel) {
      self.model = model
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      attach()
    }

    func attach() {
      guard let scrollView = enclosingScrollView, model.scrollView !== scrollView else {
        model.read()
        return
      }
      observers.forEach(NotificationCenter.default.removeObserver)
      model.scrollView = scrollView
      scrollView.contentView.postsBoundsChangedNotifications = true
      scrollView.documentView?.postsFrameChangedNotifications = true
      let center = NotificationCenter.default
      let update: @Sendable (Notification) -> Void = { [model] _ in
        MainActor.assumeIsolated { model.read() }
      }
      observers = [
        center.addObserver(
          forName: NSView.boundsDidChangeNotification, object: scrollView.contentView,
          queue: .main, using: update),
        center.addObserver(
          forName: NSView.frameDidChangeNotification, object: scrollView.documentView,
          queue: .main, using: update),
        center.addObserver(
          forName: NSView.frameDidChangeNotification, object: scrollView,
          queue: .main, using: update),
        center.addObserver(
          forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: .main
        ) { [model] _ in
          MainActor.assumeIsolated { model.userScrolls += 1 }
        },
      ]
      model.read()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
  }
}

/// The thumb: hidden at rest, shown while scrolling, brighter and wider under the pointer or
/// while dragged.
private struct ScrollBar: View {
  let model: ScrollBarModel
  @State private var hovered = false
  @State private var dragStart: CGFloat?
  @State private var shown = false

  var body: some View {
    GeometryReader { proxy in
      if model.scrollable {
        let track = proxy.size.height
        let thumb = max(28, track * model.viewport / model.content)
        let range = max(1, model.content - model.viewport)
        let y = (track - thumb) * min(1, max(0, model.offset / range))
        let active = hovered || dragStart != nil
        // Soft ends: the thumb fades out at its top and bottom instead of stopping hard.
        Capsule()
          .fill(
            LinearGradient(
              stops: [
                .init(color: .white.opacity(active ? 0.1 : 0), location: 0),
                .init(color: .white.opacity(active ? 0.55 : 0.35), location: 0.25),
                .init(color: .white.opacity(active ? 0.55 : 0.35), location: 0.75),
                .init(color: .white.opacity(active ? 0.1 : 0), location: 1),
              ], startPoint: .top, endPoint: .bottom)
          )
          .frame(width: active ? 5 : 3, height: thumb)
          .frame(width: 8, height: thumb, alignment: .trailing)
          .contentShape(Rectangle())
          .offset(y: y)
          .smoothHover($hovered)
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { drag in
                let start = dragStart ?? model.offset
                if dragStart == nil { dragStart = start }
                let perPoint = range / max(1, track - thumb)
                model.scroll(to: start + drag.translation.height * perPoint)
              }
              .onEnded { _ in withAnimation(Motion.hover) { dragStart = nil } }
          )
          .opacity(shown || active ? 1 : 0)
          .allowsHitTesting(shown || active)
          .animation(Motion.hover, value: active)
      }
    }
    .frame(width: 8)
    // Shows on each scroll by hand, never for layout such as the island opening, and fades
    // out a second after the last one unless held.
    .task(id: model.userScrolls) {
      guard model.scrollable, model.userScrolls > 0 else { return }
      if !shown { withAnimation(.easeOut(duration: 0.15)) { shown = true } }
      do { try await Task.sleep(for: .seconds(1)) } catch { return }
      if !hovered && dragStart == nil {
        withAnimation(.easeOut(duration: 0.3)) { shown = false }
      }
    }
    .onChange(of: hovered) { _, inside in
      guard !inside, dragStart == nil else { return }
      Task {
        try? await Task.sleep(for: .seconds(1))
        if !hovered && dragStart == nil { withAnimation(.easeOut(duration: 0.3)) { shown = false } }
      }
    }
    .accessibilityHidden(true)
  }
}
