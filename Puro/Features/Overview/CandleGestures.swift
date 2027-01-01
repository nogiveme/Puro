import SwiftUI
import UIKit

/// 普通单指横滑交给抽屉。只有按住后才开始跟踪柱体，平移历史必须使用双指。
struct CandleGestures: UIViewRepresentable {
    let axis: CandleAxis
    let total: Int
    let window: CandleWindow
    let inspect: (Int, Bool) -> Void
    let update: (CandleWindow) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        let handler = context.coordinator
        let tap = UITapGestureRecognizer(target: handler, action: #selector(Coordinator.tap(_:)))
        let press = UILongPressGestureRecognizer(target: handler, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.33
        tap.require(toFail: press)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(handler.pinch)
        view.addGestureRecognizer(handler.pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.chart = self }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var chart: CandleGestures
        private var initial: CandleWindow?
        private var anchor: CGFloat = 1
        private var scale: CGFloat = 1
        private var drag: CGFloat = 0
        let pan = UIPanGestureRecognizer()
        let pinch = UIPinchGestureRecognizer()

        init(_ chart: CandleGestures) {
            self.chart = chart
            super.init()
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            for gesture in [pan as UIGestureRecognizer, pinch] {
                gesture.delegate = self
                gesture.addTarget(self, action: #selector(transform(_:)))
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === pan || other === pinch
        }

        @objc func tap(_ sender: UITapGestureRecognizer) {
            chart.inspect(chart.axis.index(at: sender.location(in: sender.view).x), true)
        }

        @objc func press(_ sender: UILongPressGestureRecognizer) {
            guard sender.state == .began || sender.state == .changed else { return }
            chart.inspect(chart.axis.index(at: sender.location(in: sender.view).x), false)
        }

        @objc private func transform(_ sender: UIGestureRecognizer) {
            if sender.state == .began || sender.state == .changed {
                let axis = chart.axis
                if initial == nil {
                    initial = chart.window
                    anchor = min(1, max(0, (sender.location(in: sender.view).x - axis.inset) / axis.plotWidth))
                    drag = 0
                    scale = 1
                }
                if sender === pinch { scale = pinch.scale }
                if sender === pan { drag = pan.translation(in: pan.view).x / axis.plotWidth }
                if let initial {
                    chart.update(initial.adjusted(total: chart.total, scale: scale, drag: drag, anchor: anchor))
                }
            } else if ![pan as UIGestureRecognizer, pinch].contains(where: {
                $0.state == .began || $0.state == .changed
            }) {
                initial = nil
            }
        }
    }
}
