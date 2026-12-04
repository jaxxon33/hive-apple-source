#if HIVE2
import SwiftUI

/// Paul (2026-10-09): the quiet pulse was too subtle. A thick ring with
/// dashes running round the cell and a glow; Reduce Motion keeps it solid.
struct WorkingHexRing: View {
    var color: Color = .black
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        // The glow is drawn once on the still ring; only the dashes move, in
        // Core Animation (MovingStroke), so the ring costs no app CPU per frame.
        ZStack {
            Hexagon().stroke(color.opacity(reduceMotion ? 1 : 0.35), lineWidth: 7)
                .shadow(color: Color(light: .clear, dark: .white.opacity(0.8)), radius: 6)
            if !reduceMotion {
                MovingStroke(path: { Hexagon().path(in: $0) }, color: color, lineWidth: 7,
                             motion: .dashes(pattern: [24, 16], travel: 40, period: 1.2))
            }
        }
        .padding(5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
