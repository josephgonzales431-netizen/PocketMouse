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

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.moveSensitivity = moveSensitivity
        view.scrollSensitivity = scrollSensitivity
        view.onMove = onMove
        view.onScroll = onScroll
        view.onLeftClick = onLeftClick
        view.onRightClick = onRightClick
    }

    final class Surface: UIView {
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
            if active.isEmpty {
                peak = 0
                distance = 0
                scrollRemainder = 0
                xRemainder = 0
                yRemainder = 0
                beganAt = ProcessInfo.processInfo.systemUptime
            }
            active.formUnion(touches)
            peak = max(peak, active.count)
            last = centroid()
            scrollRemainder = 0
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            let p = centroid()
            let dx = p.x - last.x
            let dy = p.y - last.y
            last = p
            distance += hypot(dx, dy)
            if active.count == 2 {
                scrollRemainder -= dy * max(0.5, scrollSensitivity) / 8
                let wheel = HIDInput.clamp(scrollRemainder)
                if wheel != 0 {
                    scrollRemainder -= CGFloat(wheel)
                    onScroll(wheel)
                }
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
            active.subtract(touches)
            last = centroid()
            if active.isEmpty {
                if distance < 8 && ProcessInfo.processInfo.systemUptime - beganAt < 0.35 {
                    if peak == 1 { onLeftClick() }
                    if peak == 2 { onRightClick() }
                }
                peak = 0
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.removeAll()
            peak = 0
            distance = 0
            scrollRemainder = 0
        }
    }
}
#endif
