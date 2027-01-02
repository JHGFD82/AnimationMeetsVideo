import SwiftUI

/// How far something is, 0...1, as a ring drawn in `color`. Drawn, not a
/// `ProgressView`, whose ring stays dark over a picture.
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 3
    var color = Color.white

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .decorative()
    }
}
