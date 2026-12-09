import CoreGraphics
import Foundation

/// Cuts the subject out of every frame of one shot (docs/subject-mask.md):
/// Vision finds it, frames that agree on its colors repair those that
/// don't, and the edge snaps to the drawn outline.
struct SubjectMasker: Sendable {
    /// How a frame's matte was come by.
    enum Outcome: String, Sendable {
        /// Vision's, which the shot's colors agree with.
        case agreed
        /// From the colors of other frames: Vision found nothing, or
        /// something else.
        case repaired
        /// Vision's unchecked, or empty: the shot's colors can't tell the
        /// subject from the background. One to look at.
        case unsure
        /// The person fixed it (`SubjectEdit`), so it is trusted.
        case fixed
    }

    struct Frame: Sendable {
        var matte: SubjectMatte
        var outcome: Outcome
        /// How far the shot's colors agree with Vision's matte, 0...1.
        var agreement: Double
    }

    /// What is kept of a frame between the two passes.
    private struct Survey: Sendable {
        var found: SubjectMatte?
        var colors: SubjectColors?
        /// What the person's fixes settle (`SubjectFixing.labels`), for a
        /// frame they fixed.
        var fixed: [UInt8]?
    }

    /// The least agreement at which a frame's matte is trusted.
    static let trusted = 0.94
    /// How many of the nearest trusted frames a frame's palette is from:
    /// footage animated "on threes" holds each drawing three frames.
    static let references = 12
    /// How long an edge, for a frame 1080 high, what the colors add to a
    /// repaired frame beyond Vision's matte must join it along.
    static let joined = 30

    private var surveys: [Survey] = []
    /// The shot's still background (`SubjectPlate`), from the survey.
    private var plate: SubjectPlate?
    /// Off for footage without outlines (`InkSnap.lines`).
    private let usesInk: Bool
    private(set) var agreements: [Double] = []
    private(set) var trustedFrames: [Int] = []

    /// Looks at each frame once, in order. `detect` is Vision outside
    /// tests, as `segment` is macOS's click to segment. A frame with
    /// `edits` is as they make it, and trusted: it teaches the others.
    init(
        frameCount: Int, picture: (Int) throws -> SubjectPicture,
        edits: [Int: [SubjectEdit]] = [:],
        usesInk: Bool = true,
        detect: (SubjectPicture) -> SubjectMatte? = SubjectDetector.matte,
        segment: (SubjectPicture, CGPoint) -> SubjectMatte? = SubjectDetector.object
    ) rethrows {
        self.usesInk = usesInk
        for index in 0..<frameCount {
            let picture = try picture(index)
            var found = detect(picture)
            var fixed: [UInt8]?
            if let frameEdits = edits[index], !frameEdits.isEmpty {
                let labels = SubjectFixing.labels(frameEdits, picture: picture, lines: InkSnap.lines(of: picture, usesInk: usesInk), segment: segment)
                let empty = SubjectMatte(width: picture.width, height: picture.height, values: .init(repeating: 0, count: picture.width * picture.height))
                found = SubjectFixing.applying(labels, to: found ?? empty)
                fixed = labels
            }
            surveys.append(Survey(found: found, colors: found.map { SubjectColors(picture, matte: $0) }, fixed: fixed))
            if plate == nil { plate = SubjectPlate(width: picture.width, height: picture.height) }
            plate?.add(picture, found: found)
        }
        plate?.finish()
        judge()
    }

    /// The frames the person fixed.
    var fixedFrames: [Int] { surveys.indices.filter { surveys[$0].fixed != nil } }

    /// Finds the frames to trust: those the rest agree with. Starting from
    /// every frame, each round leaves out those that don't fit, whose
    /// mistakes would teach the subject's colors as the background's.
    private mutating func judge() {
        let detected = surveys.indices.filter { surveys[$0].colors != nil }
        let fixed = Set(fixedFrames)
        var kept = detected
        agreements = Array(repeating: 0, count: surveys.count)
        for _ in 0..<4 {
            let palette = SubjectPalette(kept.compactMap { surveys[$0].colors })
            for index in detected {
                agreements[index] = surveys[index].colors.map(palette.agreement) ?? 0
            }
            let fitting = detected.filter { agreements[$0] >= Self.trusted || fixed.contains($0) }
            if fitting == kept { break }
            kept = fitting
            if kept.isEmpty { break }
        }
        // A few that happen to fit, out of many that don't, say nothing.
        trustedFrames = kept.count * 4 >= detected.count ? kept : kept.filter(fixed.contains)
    }

    /// The matte of frame `index`, whose picture is `picture`.
    func frame(_ index: Int, picture: SubjectPicture) -> Frame {
        let width = picture.width, height = picture.height
        let lines = InkSnap.lines(of: picture, usesInk: usesInk)
        let found = surveys[index].found
        let fixed = surveys[index].fixed
        // What the person settled stays settled, before and after the snap.
        func settled(_ labels: [UInt8]) -> SubjectMatte {
            guard let fixed else { return InkSnap.settled(labels, lines: lines, width: width, height: height) }
            let held = zip(fixed, labels).map { $0 == InkSnap.unknown ? $1 : $0 }
            return SubjectFixing.applying(fixed, to: InkSnap.settled(held, lines: lines, width: width, height: height))
        }
        guard !trustedFrames.isEmpty else {
            let labels = found.map { Self.labels(from: $0, picture: picture) } ?? Array(repeating: InkSnap.background, count: width * height)
            return Frame(matte: settled(labels), outcome: fixed == nil ? .unsure : .fixed, agreement: agreements[index])
        }
        let nearest = trustedFrames.sorted { abs($0 - index) < abs($1 - index) }.prefix(Self.references)
        let likelihoods = SubjectPalette(nearest.compactMap { surveys[$0].colors }).likelihoods(of: picture)
        // A fixed frame's matte is as the person left it, so the colors
        // settle only its edge, as Vision's.
        let agrees = agreements[index] >= Self.trusted || fixed != nil
        // What the colors alone say. Ink is the same color in the character
        // and behind it. Specks are noise, or a detail that shares a color
        // with the other side. What is round them decides both.
        var labels = zip(likelihoods, lines.ink).map { likelihood, ink in
            if ink >= InkSnap.inked { return InkSnap.unknown }
            return likelihood >= 204 ? InkSnap.subject : likelihood <= 51 ? InkSnap.background : InkSnap.unknown
        }
        let side = picture.scaled(20)
        Regions.forget(smallerThan: side * side, in: &labels, width: width, height: height)
        if agrees, let found {
            // They settle only the edge of Vision's matte: the pale rim of
            // a shape would be lost where its outline has a gap.
            labels = zip(Self.labels(from: found, picture: picture), labels).map { $0 == InkSnap.unknown ? $1 : $0 }
            Self.openGaps(in: &labels, likelihoods: likelihoods, picture: picture)
        }
        var matte = settled(labels)
        if !agrees, let found {
            matte = Self.anchored(matte, to: found, likelihoods: likelihoods, picture: picture)
        }
        if fixed == nil, let plate {
            matte = plate.removing(from: matte, picture: picture)
        }
        return Frame(
            matte: matte,
            outcome: fixed != nil ? .fixed : agrees ? .agreed : .repaired, agreement: agreements[index]
        )
    }

    /// A frame repaired from the colors, kept to what Vision found in it
    /// where it found anything: the colors alone take in what shares the
    /// subject's colors anywhere (dark furniture beside dark hair) and
    /// open what the palette hasn't seen (eye whites, the inside of a
    /// mouth). So what the colors add beyond Vision's matte is kept only
    /// where it joins it along `joined` pixels of edge or more, as the
    /// rest of a subject Vision cut short does, and not by a thread (a
    /// handle touching a lock of hair); and a hole they open inside it is
    /// filled, unless its colors are surely the background's (between
    /// hair and arm).
    static func anchored(_ matte: SubjectMatte, to found: SubjectMatte, likelihoods: [UInt8], picture: SubjectPicture) -> SubjectMatte {
        let width = matte.width, height = matte.height
        guard found.width == width, found.height == height, found.values.contains(where: { $0 > 127 }) else { return matte }
        let near = found.grown(by: picture.scaled(8)).values
        let joined = picture.scaled(Self.joined)
        var anchored = matte
        let added = zip(matte.values, near).map { $0 > 127 && $1 <= 127 }
        for area in Regions.areas(of: added, width: width, height: height) {
            let edge = area.filter { i in
                let x = i % width
                return (x > 0 && near[i - 1] > 127) || (x < width - 1 && near[i + 1] > 127)
                    || (i >= width && near[i - width] > 127) || (i + width < near.count && near[i + width] > 127)
            }.count
            guard edge < joined else { continue }
            for i in area { anchored.values[i] = 0 }
        }
        let background = anchored.values.map { $0 <= 127 }
        for area in Regions.areas(of: background, width: width, height: height) {
            let framed = area.contains { $0 % width == 0 || $0 % width == width - 1 || $0 < width || $0 >= width * (height - 1) }
            guard !framed else { continue }
            let inside = area.filter { found.values[$0] > 127 }.count
            let surely = area.filter { likelihoods[$0] <= 13 }.count
            guard 2 * inside >= area.count, 2 * surely < area.count else { continue }
            for i in area { anchored.values[i] = 255 }
        }
        return anchored
    }

    /// Vision's matte with its edge, which is a few pixels off, unknown,
    /// and its small holes filled: it fills in real gaps, so those it
    /// leaves are mistakes.
    private static func labels(from found: SubjectMatte, picture: SubjectPicture) -> [UInt8] {
        let reach = picture.scaled(8), hole = picture.scaled(60)
        var outside = found.values.map { $0 == 0 ? InkSnap.background : InkSnap.unknown }
        Regions.forget(smallerThan: hole * hole, in: &outside, width: found.width, height: found.height, keepingAtEdges: true)
        let found = SubjectMatte(width: found.width, height: found.height, values: outside.map { $0 == InkSnap.unknown ? 255 : 0 })
        return zip(found.shrunk(by: reach).values, found.grown(by: reach).values).map { surely, maybe in
            surely != 0 ? InkSnap.subject : maybe == 0 ? InkSnap.background : InkSnap.unknown
        }
    }

    /// Background seen through the subject (between hair and arm), which
    /// Vision fills in: areas in it that are surely the background's color.
    private static func openGaps(in labels: inout [UInt8], likelihoods: [UInt8], picture: SubjectPicture) {
        let width = picture.width, height = picture.height
        var gaps = zip(labels, likelihoods).map { $0 != InkSnap.background && $1 <= 13 ? InkSnap.background : InkSnap.unknown }
        let side = picture.scaled(14)
        Regions.forget(smallerThan: side * side, in: &gaps, width: width, height: height)
        let around = PlaneFilter.highest(gaps, width: width, height: height, reach: picture.scaled(8))
        for i in labels.indices {
            if gaps[i] == InkSnap.background {
                labels[i] = InkSnap.background
            } else if around[i] != 0, labels[i] == InkSnap.subject, likelihoods[i] < 230 {
                labels[i] = InkSnap.unknown
            }
        }
    }
}

/// Connected areas of one label.
enum Regions {
    /// The areas where `inside` is true, each as its pixels' indices,
    /// joined side to side.
    static func areas(of inside: [Bool], width: Int, height: Int) -> [[Int]] {
        var seen = [Bool](repeating: false, count: inside.count)
        var areas: [[Int]] = []
        for start in inside.indices where inside[start] && !seen[start] {
            var area = [start]
            seen[start] = true
            func reach(_ j: Int) {
                guard inside[j], !seen[j] else { return }
                seen[j] = true
                area.append(j)
            }
            var next = 0
            while next < area.count {
                let i = area[next], x = i % width
                next += 1
                if x > 0 { reach(i - 1) }
                if x < width - 1 { reach(i + 1) }
                if i >= width { reach(i - width) }
                if i + width < inside.count { reach(i + width) }
            }
            areas.append(area)
        }
        return areas
    }

    /// Makes every area of fewer than `size` pixels unknown, but for those
    /// reaching the frame's edges when `keepingAtEdges`.
    static func forget(smallerThan size: Int, in labels: inout [UInt8], width: Int, height: Int, keepingAtEdges: Bool = false) {
        var seen = [Bool](repeating: false, count: labels.count)
        var area: [Int] = []
        labels.withUnsafeMutableBufferPointer { labels in
            seen.withUnsafeMutableBufferPointer { seen in
                for start in 0..<labels.count where !seen[start] && labels[start] != InkSnap.unknown {
                    let label = labels[start]
                    func reach(_ i: Int) {
                        guard !seen[i], labels[i] == label else { return }
                        seen[i] = true
                        area.append(i)
                    }
                    area.removeAll(keepingCapacity: true)
                    reach(start)
                    var next = 0
                    while next < area.count {
                        let i = area[next], x = i % width
                        next += 1
                        if x > 0 { reach(i - 1) }
                        if x < width - 1 { reach(i + 1) }
                        if i >= width { reach(i - width) }
                        if i + width < labels.count { reach(i + width) }
                    }
                    guard area.count < size else { continue }
                    if keepingAtEdges, area.contains(where: { $0 % width == 0 || $0 % width == width - 1 || $0 < width || $0 >= labels.count - width }) {
                        continue
                    }
                    for i in area { labels[i] = InkSnap.unknown }
                }
            }
        }
    }
}
