import SwiftUI

/// Slow, soft colour that shows how things are going. Holds still when Reduce Motion is on.
struct Backdrop: View {
    let phase: StickModel.Phase
    @AppStorage("theme") private var theme = Theme.indigo
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        Group {
            if let colors = palette?.mesh(scheme) {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || activeState == .inactive)) { context in
                    let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                    MeshGradient(width: 3, height: 3, points: points(time), colors: colors)
                }
                .animation(.smooth(duration: 1.2), value: colors)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var palette: Palette? {
        guard let palette = theme.palette else { return nil }
        return switch phase {
        case .ready: palette
        case .working: palette.swapped
        case .finished: .finished
        case .failed: .failed
        }
    }

    /// Edges stay put; only the middle points drift.
    private func points(_ time: Double) -> [SIMD2<Float>] {
        func drift(_ speed: Double, _ offset: Double) -> Float { Float(0.5 + 0.16 * sin(time * speed + offset)) }
        return [
            [0, 0], [drift(0.31, 0), 0], [1, 0],
            [0, drift(0.23, 1)], [drift(0.27, 2), drift(0.37, 3)], [1, drift(0.29, 4)],
            [0, 1], [drift(0.25, 5), 1], [1, 1],
        ]
    }
}
