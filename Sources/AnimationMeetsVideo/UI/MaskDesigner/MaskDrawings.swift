import CoreGraphics
import CoreMedia
import Foundation
import Observation

/// The drawings of the shot the Mask Designer is open on, and a small
/// picture of each with the matte over it (`MaskDrawingStrip`). They are
/// found in the background from the clip's start, once; an edit of the mask
/// only has their pictures drawn again.
@MainActor @Observable
final class MaskDrawings {
    /// What the strip is of.
    struct Subject: Equatable {
        var project: EditingProject
        var timelineID: UUID
        var clipID: UUID
        var maskID: UUID
        /// The one part to show, for Solo.
        var solo: UUID?
        var copies: ViewerCopyIndex?
        /// Counts the mattes made for Subject Mask (`SubjectMaskMaker.version`).
        var mattes = 0
    }

    struct Drawing: Identifiable, Equatable {
        /// From 1.
        var number: Int
        var start: CMTime
        /// The first frame of the next; nil for the last found.
        var next: CMTime?
        /// Nil until its last frame is found.
        var frames: Int?

        var id: CMTime { start }
    }

    /// How tall the pictures are, in pixels: twice the strip's points.
    static let pixels: CGFloat = 96

    private var runs = DrawingRuns()
    /// Whether the whole clip has been looked through.
    private(set) var isDone = false
    /// Goes up when the pictures are to be drawn again.
    private(set) var version = 0
    /// The start of the drawing at the playhead; nil until it is found.
    private(set) var current: CMTime?
    /// Looking stops while the timeline plays, which needs the decoder.
    @ObservationIgnored var isPaused = false {
        didSet { if isPaused { stopLooking() } else { look() } }
    }

    @ObservationIgnored private var playhead = CMTime.zero
    @ObservationIgnored private var range = CMTimeRange.zero
    @ObservationIgnored private var frame = CMTime.zero
    /// The next frame to look at.
    @ObservationIgnored private var reached = CMTime.zero
    /// What the mask cuts, which the drawings are told apart by.
    @ObservationIgnored private var source: MaskPicture?
    /// The same with the matte over it, small.
    @ObservationIgnored private var tinted: MaskPicture?
    @ObservationIgnored private var mattes = 0
    @ObservationIgnored private var pictures: [CMTime: (version: Int, image: CGImage)] = [:]
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?

    var all: [Drawing] {
        let starts = runs.starts
        return starts.indices.map { index in
            let next = index + 1 < starts.count ? starts[index + 1] : nil
            let end = next ?? (isDone ? range.end : nil)
            let frames = end.map { Int((CMTimeSubtract($0, starts[index]).seconds / frame.seconds).rounded()) }
            return Drawing(number: index + 1, start: starts[index], next: next, frames: frames)
        }
    }

    /// Shows `subject`, at once the first time and then once edits rest.
    func follow(_ subject: Subject) {
        let isFirst = source == nil
        settling?.cancel()
        settling = Task { [weak self] in
            if !isFirst { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            self?.take(subject)
        }
    }

    /// The playhead's time, on a frame.
    func show(_ time: CMTime) {
        playhead = time
        findCurrent()
    }

    func stop() {
        settling?.cancel()
        stopLooking()
    }

    /// The picture made last of the drawing from `time`, if any, even of
    /// the mask as it was.
    func kept(at time: CMTime) -> CGImage? { pictures[time]?.image }

    func picture(at time: CMTime) async -> CGImage? {
        if let made = pictures[time], made.version == version { return made.image }
        let version = version
        guard let tinted, let image = await tinted.drawn(at: time)?.value, version == self.version else { return nil }
        pictures[time] = (version, image)
        return image
    }

    private func take(_ subject: Subject) {
        guard let timeline = subject.project.timeline(id: subject.timelineID),
              let clip = subject.project.clipAndLayer(subject.clipID, in: subject.timelineID)?.clip,
              let cut = MaskPicture(before: subject.maskID, ofClip: subject.clipID, in: subject.timelineID, of: subject.project, copies: subject.copies),
              let shown = MaskPicture(
                  showing: subject.maskID, solo: subject.solo, ofClip: subject.clipID, in: subject.timelineID, of: subject.project,
                  copies: subject.copies, height: Self.pixels
              )
        else { return }
        if source?.key != cut.key {
            stopLooking()
            source = cut
            range = CMTimeRange(start: clip.startOffset, end: clip.endOffset)
            frame = timeline.frameDuration
            reached = range.start
            runs = DrawingRuns()
            pictures = [:]
            isDone = reached >= range.end
            findCurrent()
        } else if source?.matches(cut) != true {
            // The same footage, read from its copies from here on.
            stopLooking()
            source = cut
        }
        if tinted?.matches(shown) != true || mattes != subject.mattes {
            tinted = shown
            mattes = subject.mattes
            version += 1
        }
        look()
    }

    private func look() {
        guard looking == nil, !isPaused, !isDone, let source else { return }
        looking = Task(priority: .utility) { [weak self] in
            while let time = self?.reached, self?.isDone == false {
                let small = await source.brightness(at: time)
                guard !Task.isCancelled else { return }
                self?.add(small, at: time)
            }
            // Not another's, begun since this one was stopped.
            if !Task.isCancelled { self?.looking = nil }
        }
    }

    private func stopLooking() {
        looking?.cancel()
        looking = nil
    }

    /// A frame that couldn't be drawn is passed over.
    private func add(_ small: [Double]?, at time: CMTime) {
        var found = runs
        if let small, found.add(small, at: time) { runs = found }
        reached = CMTimeAdd(time, frame)
        if reached >= range.end { isDone = true }
        findCurrent()
    }

    /// The last drawing found goes on until another is, so it is only the
    /// playhead's once the frames up to there have been looked at.
    private func findCurrent() {
        let at = playhead < reached || isDone ? runs.starts.last { $0 <= playhead } : nil
        if at != current { current = at }
    }
}
