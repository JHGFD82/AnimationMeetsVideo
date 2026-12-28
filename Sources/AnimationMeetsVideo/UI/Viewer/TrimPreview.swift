import AVFoundation
import CoreMedia
import Observation
import SwiftUI

/// Which of a clip's frames the trim preview shows: both ends while its
/// footage is slipped, or the end being trimmed.
enum TrimPreviewFrames: Equatable {
    case both, first, last

    var showsFirst: Bool { self != .last }
    var showsLast: Bool { self != .first }
}

/// Where a trim preview's frames are read from: a video file, or a nested
/// timeline's composition.
enum TrimPreviewSource: Equatable {
    case file(URL)
    case timeline(TimelinePreview)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.file(let a), .file(let b)): a == b
        case (.timeline(let a), .timeline(let b)): a === b
        default: false
        }
    }
}

/// One picture of a trim preview: a frame of a source, at its file's time
/// or the nested timeline's own, and how its label reads.
struct TrimPreviewFrame: Equatable {
    var source: TrimPreviewSource
    var time: CMTime
    /// The same frame in the clip's source time.
    var label: CMTime
    /// The rate the label counts frames at: a nested timeline's own, or nil
    /// for the viewer's.
    var labelFrameRate: Double?
}

/// The first and last frames of a clip while its footage is being slipped,
/// shown side by side over the viewer so the person sees exactly which
/// part of the footage the clip will play; while an edge is trimmed, the
/// frame at that edge alone. With the Trim tool on a cut, the frames either
/// side of it, of two clips.
@MainActor
@Observable
final class TrimPreviewModel {
    private(set) var isActive = false
    private(set) var frames = TrimPreviewFrames.both
    private(set) var firstFrame: CGImage?
    private(set) var lastFrame: CGImage?
    /// The frames' times in the clip's source, for their labels.
    private(set) var firstTime: CMTime = .zero
    private(set) var lastTime: CMTime = .zero
    /// The rate the labels count frames at: a nested timeline's own, or
    /// nil for the viewer's.
    private(set) var labelFrameRate: Double?
    private(set) var lastLabelFrameRate: Double?
    /// Whether the frames are those either side of a cut: the first is the
    /// last of the clip before it, and the last the first of the one after.
    private(set) var isCut = false

    private struct Request: Equatable {
        var first: Place?
        var last: Place?
    }

    private struct Place: Equatable {
        var source: TrimPreviewSource
        var time: CMTime
    }

    @ObservationIgnored private var sources: (first: TrimPreviewSource?, last: TrimPreviewSource?)
    @ObservationIgnored private var request: Task<Void, Never>?
    /// What the frames shown, or being read, are of.
    @ObservationIgnored private var requested: Request?
    /// The newest request, waiting for the one being read to finish.
    @ObservationIgnored private var waiting: Request?
    /// Counts reads, so one let go by `clear` doesn't start the next.
    @ObservationIgnored private var generation = 0

    /// Shows the frames of `source` at the times given: file times, or the
    /// nested timeline's own. `labelFirst` and `labelLast` are the same
    /// frames in the clip's source time, counted at `labelFrameRate` when
    /// it is given.
    ///
    /// A drag asks for a new frame at every step, faster than frames can be
    /// read. One read runs at a time and isn't cut short, and when it
    /// finishes the newest step's frame is read next, so the picture keeps
    /// following the pointer. Cancelling each read for the next showed
    /// nothing new until the drag paused.
    func show(
        _ source: TrimPreviewSource, first: CMTime, last: CMTime, labelFirst: CMTime, labelLast: CMTime,
        labelFrameRate: Double? = nil, frames: TrimPreviewFrames = .both
    ) {
        show(
            first: TrimPreviewFrame(source: source, time: first, label: labelFirst, labelFrameRate: labelFrameRate),
            last: TrimPreviewFrame(source: source, time: last, label: labelLast, labelFrameRate: labelFrameRate),
            frames: frames, isCut: false
        )
    }

    /// Shows the frames either side of a cut, or the one there is.
    func showCut(outgoing: TrimPreviewFrame?, incoming: TrimPreviewFrame?) {
        guard outgoing != nil || incoming != nil else { return clear() }
        show(first: outgoing, last: incoming, frames: incoming == nil ? .first : outgoing == nil ? .last : .both, isCut: true)
    }

    private func show(first: TrimPreviewFrame?, last: TrimPreviewFrame?, frames: TrimPreviewFrames, isCut: Bool) {
        isActive = true
        self.frames = frames
        if self.isCut != isCut { self.isCut = isCut }
        firstTime = first?.label ?? .zero
        lastTime = last?.label ?? .zero
        if labelFrameRate != first?.labelFrameRate { labelFrameRate = first?.labelFrameRate }
        if lastLabelFrameRate != last?.labelFrameRate { lastLabelFrameRate = last?.labelFrameRate }
        if first?.source != sources.first {
            sources.first = first?.source
            firstFrame = nil
            requested = nil
        }
        if last?.source != sources.last {
            sources.last = last?.source
            lastFrame = nil
            requested = nil
        }
        let wanted = Request(
            first: frames.showsFirst ? first.map { Place(source: $0.source, time: $0.time) } : nil,
            last: frames.showsLast ? last.map { Place(source: $0.source, time: $0.time) } : nil
        )
        guard wanted != requested else {
            waiting = nil
            return
        }
        waiting = wanted
        readNext()
    }

    /// Reads the waiting request's frames, unless a read is under way, which
    /// reads it once done.
    private func readNext() {
        guard request == nil, let next = waiting else { return }
        waiting = nil
        requested = next
        let generation = generation
        request = Task {
            let first = await Self.image(at: next.first)
            let last = Task.isCancelled ? nil : await Self.image(at: next.last)
            guard generation == self.generation else { return }
            request = nil
            // Not one of a clip no longer shown on that side.
            if let first, next.first?.source == sources.first { firstFrame = first }
            if let last, next.last?.source == sources.last { lastFrame = last }
            readNext()
        }
    }

    private static func image(at place: Place?) async -> CGImage? {
        switch place?.source {
        case .file(let url)?: await image(of: url, at: place?.time ?? .zero)
        // At the size a file's are read at.
        case .timeline(let preview)?:
            await preview.image(at: place?.time ?? .zero, height: 270)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        case nil: nil
        }
    }

    private nonisolated static func image(of url: URL, at time: CMTime) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 960, height: 540)
        return try? await generator.image(at: MediaTrackCache.shared.readTime(time, in: url)).image
    }

    func clear() {
        generation += 1
        request?.cancel()
        request = nil
        requested = nil
        waiting = nil
        isActive = false
        firstFrame = nil
        lastFrame = nil
        sources = (nil, nil)
        labelFrameRate = nil
        lastLabelFrameRate = nil
        isCut = false
    }
}

/// The frames of a `TrimPreviewModel`, side by side.
struct TrimPreviewOverlay: View {
    let model: TrimPreviewModel
    let frameRate: Double
    let aspectRatio: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            if model.frames.showsFirst { frame(model.firstFrame, label: model.isCut ? "Before the cut" : "First frame", time: model.firstTime, rate: model.labelFrameRate) }
            if model.frames.showsLast { frame(model.lastFrame, label: model.isCut ? "After the cut" : "Last frame", time: model.lastTime, rate: model.lastLabelFrameRate) }
        }
        .padding(Design.Space.rail)
        .background(Design.Surface.well.color.opacity(0.94), in: RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous)
                .strokeBorder(Design.bevelEdge, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
    }

    private func frame(_ image: CGImage?, label: String, time: CMTime, rate: Double?) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            HStack {
                Text(label)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                Spacer()
                Text(time.timecode(frameRate: rate ?? frameRate))
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textPrimary)
            }
        }
    }
}
