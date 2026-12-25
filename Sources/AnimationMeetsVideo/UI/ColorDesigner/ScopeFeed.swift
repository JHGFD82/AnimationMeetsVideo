import CoreVideo
import Foundation
import Observation
import QuartzCore

/// The viewer's picture as it changes, drawn on the scope the Color
/// Designer shows, off the main thread.
@MainActor @Observable
final class ScopeFeed {
    /// A picture to compare by, drawn gray under the scope's.
    struct Reference {
        var name: String
        var sample: ColorSample
    }

    struct Reading: Sendable {
        var sample: ColorSample
        var trace: ScopeTrace
        var ghost: ScopeTrace?
        var summary: ColorSummary?
    }

    private enum Picture: Sendable {
        case frame(HandedOver<CVPixelBuffer>)
        case sample(ColorSample)
    }

    private struct Request: Equatable, Sendable {
        /// Which picture, counted as they come.
        var picture: Int
        var shown: Picture
        var scope: ColorScope
        var space: ProjectColorSpace
        var reference: ColorSample?

        static func == (a: Request, b: Request) -> Bool {
            a.picture == b.picture && a.scope == b.scope && a.space == b.space && a.reference?.id == b.reference?.id
        }
    }

    /// The scope as it was last drawn; nil until there is a picture.
    var reading: Reading? { work.output }

    @ObservationIgnored private let id = UUID()
    @ObservationIgnored private var latest: Picture?
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var lastTaken: CFTimeInterval = 0
    @ObservationIgnored private weak var display: ViewerDisplay?
    @ObservationIgnored private var scope = ColorScope.waveform
    @ObservationIgnored private var space = ProjectColorSpace.rec709
    @ObservationIgnored private var reference: ColorSample?
    private let work = LatestWork<Request, Reading> { request in
        let sample = switch request.shown {
        case .frame(let buffer): ColorSample(buffer.value)
        case .sample(let sample): sample
        }
        return Reading(
            sample: sample, trace: ScopeTrace(sample, on: request.scope, in: request.space),
            ghost: request.reference.map { ScopeTrace($0, on: request.scope, in: request.space, isGhost: true) },
            summary: ColorSummary(sample, in: request.space)
        )
    }

    /// Follows what `display` puts on screen, in place of the last one
    /// followed; nil to stop.
    func follow(_ display: ViewerDisplay?) {
        self.display?.watch(id, nil)
        self.display = display
        display?.watch(id) { [weak self] buffer in self?.take(buffer) }
    }

    /// What is shown, and beside what.
    func show(_ scope: ColorScope, in space: ProjectColorSpace, beside reference: ColorSample?) {
        self.scope = scope
        self.space = space
        self.reference = reference
        ask()
    }

    /// A picture given in place of the viewer's, for one of the designer
    /// itself.
    func show(_ sample: ColorSample) {
        latest = .sample(sample)
        count += 1
        ask()
    }

    private func take(_ buffer: CVPixelBuffer) {
        // Twenty a second is plenty to read a scope by; the last one once
        // the viewer rests is always taken.
        let now = CACurrentMediaTime()
        if display?.isPlaying == true, now - lastTaken < 0.05 { return }
        lastTaken = now
        latest = .frame(HandedOver(value: buffer))
        count += 1
        ask()
    }

    /// The picture on screen, which may have come and been passed over just
    /// before the viewer stopped.
    func refresh() {
        guard let buffer = display?.buffer else { return }
        lastTaken = 0
        take(buffer)
    }

    private func ask() {
        guard let latest else { return }
        work.want(Request(picture: count, shown: latest, scope: scope, space: space, reference: reference))
    }
}
