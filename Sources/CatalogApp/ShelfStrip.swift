import CatalogCore
import SwiftUI

/// The pictures for the books in view, a dozen at a time
@MainActor @Observable
final class CoverStore {
    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var waiting: [String] = []
    @ObservationIgnored private var workers = 0

    func want(_ id: String, at endpoint: CatalogEndpoint) {
        guard asked.insert(id).inserted else { return }
        waiting.append(id)
        guard workers < 2 else { return }
        workers += 1
        Task {
            defer { workers -= 1 }
            try? await Task.sleep(for: .milliseconds(150)) // the rest of a screenful comes at the same time
            while !waiting.isEmpty {
                // The latest first: those are in view now
                let ids = Array(waiting.suffix(Covers.batch))
                waiting.removeLast(ids.count)
                guard let found = try? await Covers.find(ids, at: endpoint) else {
                    asked.subtract(ids) // drawn for now, and asked for again when they next come into view
                    continue
                }
                withAnimation(.easeIn(duration: 0.25)) { for (id, data) in found { images[id] = NSImage(data: data) } }
            }
        }
    }
}

/// A row of books that can grow at either end without moving what's in view. SwiftUI's own scroll views work
/// out their place again when something goes in before it, which shows as a jump.
struct ShelfStrip<Cell: View>: NSViewRepresentable {
    let browser: ShelfBrowser
    let endpoint: CatalogEndpoint
    let layout: ShelfLayout
    var isVertical = false
    // Read here so that a change to any of them comes through as an update
    let jump: ShelfBrowser.Jump
    let turns: Int
    let isIdle: Bool
    @ViewBuilder let cell: (Int) -> Cell

    func makeCoordinator() -> StripCoordinator<Cell> { StripCoordinator(self) }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scroll }

    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.update(self) }
}

/// Wheel and trackpad steps add to wherever the shelf is now. With responsive scrolling they'd go on from where it was.
private final class SteadyScrollView: NSScrollView {
    var onScroll: () -> Void = {}
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    override func scrollWheel(with event: NSEvent) {
        onScroll()
        // The glide after a swipe is added here too, so that it carries on when books go in
        guard !event.momentumPhase.isEmpty, let content = documentView else { return super.scrollWheel(with: event) }
        var place = contentView.bounds.origin
        let room = NSSize(width: content.frame.width - contentView.bounds.width, height: content.frame.height - contentView.bounds.height)
        place.x = min(max(0, place.x - event.scrollingDeltaX), max(0, room.width))
        place.y = min(max(0, place.y - event.scrollingDeltaY), max(0, room.height))
        contentView.setBoundsOrigin(place)
        reflectScrolledClipView(contentView)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class StripCoordinator<Cell: View>: NSObject {
    private var strip: ShelfStrip<Cell>
    private let steady = SteadyScrollView()
    private let content = FlippedView()
    private var cells: [String: NSHostingView<Cell>] = [:]
    private var layout: ShelfLayout
    private var jump: Int
    private var turns: Int
    /// A book to go to once there's a size to go by
    private var goal: String?
    /// A turn that ran out of books, to finish when more come
    private var owed = 0
    private var glide: (link: CADisplayLink, start: CFTimeInterval, distance: CGFloat, done: CGFloat)?

    var scroll: NSScrollView { steady }
    private var browser: ShelfBrowser { strip.browser }
    private var viewport: CGFloat { strip.isVertical ? steady.contentView.bounds.height : steady.contentView.bounds.width }
    private var offset: CGFloat { strip.isVertical ? steady.contentView.bounds.minY : steady.contentView.bounds.minX }

    init(_ strip: ShelfStrip<Cell>) {
        self.strip = strip
        layout = strip.layout
        jump = strip.jump.count
        turns = strip.turns
        goal = browserPosition(strip)
        super.init()
        steady.documentView = content
        steady.drawsBackground = false
        steady.hasVerticalScroller = strip.isVertical
        steady.autohidesScrollers = true
        steady.horizontalScrollElasticity = strip.isVertical ? .none : .automatic
        steady.verticalScrollElasticity = strip.isVertical ? .automatic : .none
        steady.onScroll = { [weak self] in self?.stop() }
        steady.contentView.postsBoundsChangedNotifications = true
        steady.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: steady.contentView)
        }
    }

    @objc private func moved() { settle() }

    func update(_ new: ShelfStrip<Cell>) {
        let old = layout, before = offset
        strip = new
        layout = new.layout
        if new.jump.count != jump {
            jump = new.jump.count
            goal = new.jump.id
            stop()
        } else if goal == nil, layout != old {
            let to = layout.offset(from: old, at: before, viewport: viewport, chosen: browser.selected) ?? before
            resize()
            scroll(to: to)
        }
        for (id, view) in cells { if let i = layout.index(of: id) { view.rootView = new.cell(i) } }
        settle()
        if new.turns != turns {
            let way = new.turns - turns
            turns = new.turns
            turn(way > 0 ? 1 : -1)
        } else if new.isIdle, owed != 0 {
            let way = owed
            owed = 0
            if browser.canGrow(later: way > 0) { turn(way) }
        }
    }

    private func resize() {
        let across = strip.isVertical ? steady.contentView.bounds.width : steady.contentView.bounds.height
        let size = strip.isVertical ? NSSize(width: across, height: max(layout.total, viewport)) : NSSize(width: max(layout.total, viewport), height: across)
        if content.frame.size != size { content.setFrameSize(size) }
    }

    private func scroll(to place: CGFloat) {
        let place = min(max(0, place), max(0, layout.total - viewport)).rounded()
        guard place != offset else { return }
        steady.contentView.setBoundsOrigin(strip.isVertical ? NSPoint(x: 0, y: place) : NSPoint(x: place, y: 0))
        steady.reflectScrolledClipView(steady.contentView)
    }

    /// Puts the books in and around the view on the shelf, and takes the others off
    private func settle() {
        guard viewport > 0 else { return }
        resize()
        if let id = goal, let i = layout.index(of: id) {
            goal = nil
            scroll(to: layout.starts[i])
        }
        let inView = layout.indices(from: offset, to: offset + viewport)
        let wanted = max(0, inView.lowerBound - 8)..<min(layout.entries.count, inView.upperBound + 8)
        let ids = Set(layout.entries[wanted].map(\.id))
        for (id, view) in cells where !ids.contains(id) {
            view.removeFromSuperview()
            cells[id] = nil
        }
        var next: NSView?
        for i in wanted.reversed() {
            let id = layout.entries[i].id, length = layout.entries[i].length
            let view = cells[id] ?? {
                let view = NSHostingView(rootView: strip.cell(i))
                view.sizingOptions = []
                cells[id] = view
                // In shelf order, which is the order VoiceOver goes in
                if let next { content.addSubview(view, positioned: .below, relativeTo: next) } else { content.addSubview(view) }
                return view
            }()
            let frame = strip.isVertical ? NSRect(x: 0, y: layout.starts[i], width: content.frame.width, height: length)
                : NSRect(x: layout.starts[i], y: 0, width: length, height: content.frame.height)
            if view.frame != frame { view.frame = frame }
            next = view
        }
        browser.position = inView.first { layout.entries[$0].record != nil }.map { layout.entries[$0].id }

        // More is fetched well before the reader gets to it
        let earlier = inView.lowerBound < 16, later = inView.upperBound > layout.entries.count - 16
        guard strip.isIdle, earlier || later else { return }
        let nearer = inView.lowerBound < layout.entries.count - inView.upperBound
        DispatchQueue.main.async { [browser, endpoint = strip.endpoint] in // not in the middle of a view update
            for side in nearer ? [false, true] : [true, false] where side ? later : earlier { browser.prepare(later: side, at: endpoint) }
        }
    }

    /// Goes on by a screenful, to a whole book
    private func turn(_ way: Int) {
        let from = offset + (glide.map { $0.distance - $0.done } ?? 0)
        let last = layout.entries.count - 1
        let place: CGFloat, reached: Bool
        if way > 0 {
            let i = layout.entries.indices.first { layout.end($0) > from + viewport + 1 } ?? last
            place = layout.starts[i]
            reached = place > layout.total - viewport
        } else {
            let i = layout.entries.indices.last { layout.starts[$0] < from - 1 } ?? 0
            place = layout.end(i) - viewport
            reached = place < 0
        }
        if reached, browser.canGrow(later: way > 0) || !browser.isDone(later: way > 0) {
            owed = way
            DispatchQueue.main.async { [browser, endpoint = strip.endpoint] in browser.grow(later: way > 0, at: endpoint) }
        }
        let distance = min(max(0, place), max(0, layout.total - viewport)) - offset
        glide?.link.invalidate()
        glide = nil
        guard abs(distance) >= 1 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return scroll(to: offset + distance) }
        let link = steady.displayLink(target: self, selector: #selector(step))
        glide = (link, CACurrentMediaTime(), distance, 0)
        link.add(to: .main, forMode: .common)
    }

    /// Steps add to the place it's at, so books going in meanwhile don't matter
    @objc private func step(_ link: CADisplayLink) {
        guard let now = glide else { return link.invalidate() }
        let t = min(1, (CACurrentMediaTime() - now.start) / 0.5)
        let done = (now.distance * (1 - pow(1 - t, 3))).rounded()
        glide?.done = done
        scroll(to: offset + done - now.done)
        if t >= 1 {
            link.invalidate()
            glide = nil
        }
    }

    private func stop() {
        glide?.link.invalidate()
        glide = nil
        owed = 0
    }
}

@MainActor private func browserPosition<Cell>(_ strip: ShelfStrip<Cell>) -> String? { strip.browser.position ?? strip.jump.id }
