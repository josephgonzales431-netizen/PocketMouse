#if os(iOS)
import SwiftUI
import UIKit

// A single touch-state machine prevents overlapping tap, pan and scroll recognizers.
struct TouchpadView: UIViewRepresentable {
    var moveSensitivity: CGFloat
    var scrollSensitivity: CGFloat
    var onMove: (Int8, Int8) -> Void
    var onScroll: (Int8) -> Void
    var onLeftClick: () -> Void
    var onRightClick: () -> Void
    var dragMode: Bool = false
    var quickDrag: Bool = false
    var mapZoom: Bool = false
    var inputEnabled: Bool = true
    var onDragReport: (Bool, Int8, Int8) -> Void = { _, _, _ in }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.dragMode != dragMode || (view.inputEnabled && !inputEnabled) {
            view.cancelDrag()
        }
        view.dragMode = dragMode
        if view.quickDrag != quickDrag || view.mapZoom != mapZoom { view.cancelDrag() }
        view.quickDrag = quickDrag
        view.mapZoom = mapZoom
        view.inputEnabled = inputEnabled
        view.onDragReport = onDragReport
        view.moveSensitivity = moveSensitivity
        view.scrollSensitivity = scrollSensitivity
        view.onMove = onMove
        view.onScroll = onScroll
        view.onLeftClick = onLeftClick
        view.onRightClick = onRightClick
    }

    static func dismantleUIView(_ uiView: Surface, coordinator: ()) {
        uiView.cancelDrag()
    }

    final class Surface: UIView {
        var dragMode = false
        var quickDrag = false
        var mapZoom = false
        var inputEnabled = true
        var onDragReport: (Bool, Int8, Int8) -> Void = { _, _, _ in }
        private var dragging = false
        private var dragSequence = false
        private var lastTapAt: TimeInterval?
        private var lastTapPosition = CGPoint.zero
        private var pendingTap: Task<Void, Never>?
        private enum TwoFingerMode { case undecided, scroll, pinch }
        private var twoFingerMode = TwoFingerMode.undecided
        private var initialCenter = CGPoint.zero
        private var initialSpan: CGFloat = 0
        private var previousSpan: CGFloat = 0
        private var lastWheelAt: TimeInterval = 0
        private var twoFingerTravel: CGFloat = 0

        func clearTapHistory() {
            pendingTap?.cancel()
            pendingTap = nil
            lastTapAt = nil
        }

        // A first tap is held locally until we know whether a drag follows.
        // Sending it immediately would make a map see a double-click and zoom.
        private func deferSingleTap(at position: CGPoint) {
            clearTapHistory()
            lastTapAt = ProcessInfo.processInfo.systemUptime
            lastTapPosition = position
            pendingTap = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 320_000_000) } catch { return }
                guard let self, !Task.isCancelled, self.inputEnabled,
                      self.active.isEmpty, !self.dragging else { return }
                self.pendingTap = nil
                self.lastTapAt = nil
                self.onLeftClick()
            }
        }

        private func span() -> CGFloat {
            let points = active.map { $0.location(in: self) }
            guard points.count == 2 else { return 0 }
            return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
        }

        private func beginTwoFingerGesture() {
            twoFingerMode = mapZoom ? .undecided : .scroll
            initialCenter = centroid()
            initialSpan = span()
            previousSpan = initialSpan
            twoFingerTravel = 0
            scrollRemainder = 0
            lastWheelAt = 0
        }

        private func sendWheelMotion(_ delta: CGFloat) {
            // Accumulate fractional travel; send one wheel notch at a time.
            // Cap backlog so rapid swipes never queue a burst of map zoom.
            let step: CGFloat = mapZoom ? 20 : 12
            scrollRemainder = max(-2, min(2, scrollRemainder + delta * max(0.5, scrollSensitivity) / step))
            let now = ProcessInfo.processInfo.systemUptime
            let interval: TimeInterval = mapZoom ? 0.065 : 0.032
            guard abs(scrollRemainder) >= 1, now - lastWheelAt >= interval else { return }
            let wheel: Int8 = scrollRemainder > 0 ? 1 : -1
            scrollRemainder -= CGFloat(wheel)
            lastWheelAt = now
            onScroll(wheel)
        }

        func cancelDrag() {
            clearTapHistory()
            if dragging {
                dragging = false
                onDragReport(false, 0, 0)
            }
            if !active.isEmpty { dragSequence = true }
        }
        var moveSensitivity: CGFloat = 1
        var scrollSensitivity: CGFloat = 1
        var onMove: (Int8, Int8) -> Void = { _, _ in }
        var onScroll: (Int8) -> Void = { _ in }
        var onLeftClick: () -> Void = {}
        var onRightClick: () -> Void = {}
        private var active: Set<UITouch> = []
        private var peak = 0
        private var last = CGPoint.zero
        private var distance: CGFloat = 0
        private var scrollRemainder: CGFloat = 0
        private var beganAt: TimeInterval = 0
        private var xRemainder: CGFloat = 0
        private var yRemainder: CGFloat = 0

        private func centroid() -> CGPoint {
            guard !active.isEmpty else { return .zero }
            let sum = active.reduce(CGPoint.zero) { result, touch in
                let p = touch.location(in: self)
                return CGPoint(x: result.x + p.x, y: result.y + p.y)
            }
            return CGPoint(x: sum.x / CGFloat(active.count), y: sum.y / CGFloat(active.count))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard inputEnabled else { return }
            if active.isEmpty {
                let now = ProcessInfo.processInfo.systemUptime
                let point = touches.first?.location(in: self) ?? .zero
                let nearby = hypot(point.x - lastTapPosition.x, point.y - lastTapPosition.y) <= 38
                let secondTap = quickDrag && !dragMode && touches.count == 1 && nearby && lastTapAt.map { now - $0 <= 0.32 } == true
                // A distant single tap starts a new gesture, not a drag.
                let deliverFirst = pendingTap != nil && !secondTap && touches.count == 1 && !dragMode
                clearTapHistory()
                if deliverFirst { onLeftClick() }
                dragSequence = dragMode || secondTap
                peak = 0
                distance = 0
                twoFingerTravel = 0
                scrollRemainder = 0
                xRemainder = 0
                yRemainder = 0
                beganAt = ProcessInfo.processInfo.systemUptime
            }
            active.formUnion(touches)
            peak = max(peak, active.count)
            last = centroid()
            scrollRemainder = 0
            if active.count == 2 { beginTwoFingerGesture() }
            if dragSequence {
                if active.count == 1 && peak == 1 && !dragging {
                    dragging = true
                    onDragReport(true, 0, 0)
                } else if active.count > 1 {
                    cancelDrag()
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard inputEnabled, !active.isEmpty else { return }
            let p = centroid()
            let dx = p.x - last.x
            let dy = p.y - last.y
            last = p
            distance += hypot(dx, dy)
            if dragSequence {
                guard dragging, active.count == 1 else { return }
                xRemainder += dx * moveSensitivity
                yRemainder += dy * moveSensitivity
                let mx = HIDInput.clamp(xRemainder)
                let my = HIDInput.clamp(yRemainder)
                xRemainder -= CGFloat(mx)
                yRemainder -= CGFloat(my)
                if mx != 0 || my != 0 { onDragReport(true, mx, my) }
                return
            }
            if active.count == 2 {
                let currentSpan = span()
                let spanDelta = currentSpan - previousSpan
                previousSpan = currentSpan
                twoFingerTravel += abs(spanDelta) + hypot(dx, dy)
                if twoFingerMode == .undecided {
                    let pinchTravel = abs(currentSpan - initialSpan)
                    let scrollTravel = abs(p.y - initialCenter.y)
                    if pinchTravel >= 9 && pinchTravel > scrollTravel * 1.15 {
                        twoFingerMode = .pinch
                    } else if scrollTravel >= 7 && scrollTravel >= pinchTravel {
                        twoFingerMode = .scroll
                    } else {
                        return
                    }
                }
                sendWheelMotion(twoFingerMode == .pinch ? spanDelta : -dy)
            } else if active.count == 1 && peak == 1 {
                xRemainder += dx * moveSensitivity
                yRemainder += dy * moveSensitivity
                let mx = HIDInput.clamp(xRemainder)
                let my = HIDInput.clamp(yRemainder)
                xRemainder -= CGFloat(mx)
                yRemainder -= CGFloat(my)
                if mx != 0 || my != 0 { onMove(mx, my) }
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if dragSequence { cancelDrag() }
            active.subtract(touches)
            last = centroid()
            if active.isEmpty {
                if inputEnabled && !dragSequence && distance < 8 && twoFingerTravel < 8 && ProcessInfo.processInfo.systemUptime - beganAt < 0.35 {
                    if peak == 1 {
                        if quickDrag {
                            deferSingleTap(at: touches.first?.location(in: self) ?? last)
                        } else {
                            onLeftClick()
                        }
                    }
                    if peak == 2 { onRightClick() }
                }
                scrollRemainder = 0
                peak = 0
                dragSequence = false
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            cancelDrag()
            active.removeAll()
            dragSequence = false
            peak = 0
            distance = 0
            scrollRemainder = 0
        }
    }
}
#endif
