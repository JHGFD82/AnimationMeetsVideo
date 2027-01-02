import CoreMedia
import Foundation

// A clip that plays backwards as the motion designer works on it: with its
// footage's time turned round, so that it plays forwards, and turned back
// as it is written (see docs/motion-designer.md, "Clips that play
// backwards"). A frame at `t` is at `sum - t`, `sum` being the clip's trims
// added up, so the clip plays the same stretch of it either way.

extension TimelineClip {
    /// The clip with its timing turned round about `sum`: every moment of
    /// the timeline plays the footage the same way from the other end.
    /// Turned round again, it plays as it did.
    func turnedRound(about sum: CMTime) -> TimelineClip {
        var clip = self
        clip.trimStart = CMTimeSubtract(sum, trimEnd)
        clip.trimEnd = CMTimeSubtract(sum, trimStart)
        clip.time.speed = time.speed.turnedRound(about: sum, until: trimEnd)
        clip.time.design = time.design.map { design in
            MotionDesign(
                points: design.points.reversed().map { point in
                    MotionDesign.Point(
                        source: CMTimeSubtract(sum, point.source), locked: point.locked,
                        easeIn: point.easeOut, easeOut: point.easeIn, smooth: point.smooth
                    )
                },
                startEase: design.endEase, endEase: design.startEase, speed: design.speed.turnedRound(about: sum, until: trimEnd)
            )
        }
        return clip
    }
}

extension AnimatedValue<Double> {
    /// A speed turned to play the other way through footage whose time is
    /// turned round about `sum`. A hold keyframe's value is that of the
    /// stretch after it, which is before it now, so the keyframe at the
    /// stretch's other end takes it. `until` is the end of what is played,
    /// where the last keyframe's speed now begins.
    func turnedRound(about sum: CMTime, until end: CMTime) -> AnimatedValue<Double> {
        let keys = keyframes
        guard let last = keys.last else { return AnimatedValue(-value) }
        let tick = CMTime(value: 1, timescale: ClipTimeMap.timescale)
        var turned: [Keyframe<Double>] = []
        for index in keys.indices.reversed() {
            let key = keys[index], time = CMTimeSubtract(sum, key.time)
            let before = index > 0 ? keys[index - 1] : nil
            // Whether the line comes to this keyframe's own value.
            let isReached = index == keys.count - 1 || !key.hold
            let holds = before?.hold == true
            let value = holds ? before!.value : key.value
            if isReached, value != key.value {
                if index < keys.count - 1 {
                    turned.append(Keyframe(time: CMTimeSubtract(time, tick), value: -key.value, easeIn: key.easeOut, generatedBy: key.generatedBy))
                } else if end > last.time {
                    turned.append(Keyframe(time: CMTimeSubtract(sum, end), value: -key.value, generatedBy: key.generatedBy, hold: true))
                }
            }
            // The stretch before the first one holds its value already.
            if index == 0, keys.count > 1, key.hold, turned.last?.hold == true, turned.last?.value == -key.value { continue }
            turned.append(Keyframe(
                time: time, value: -value, easeIn: isReached && value == key.value ? key.easeOut : nil,
                easeOut: holds ? nil : key.easeIn, generatedBy: key.generatedBy, hold: holds
            ))
        }
        return AnimatedValue(-value, keyframes: turned)
    }
}
