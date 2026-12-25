import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A shape clip with a Waveform, over a song whose samples are handed to
/// `WaveformAudio` rather than read from a file: eight seconds of a 1 kHz
/// sine, quiet at first, silent from 3 to 4 seconds and at full scale from
/// 5 to 7. Or, as `music`, partials all over the spectrum, which a graph
/// of frequencies has something to show of.
struct WaveformFixture {
    var project = EditingProject.empty
    let clipID: UUID
    let layerID: UUID
    let waveID: UUID

    init(frame: CGSize = CGSize(width: 1920, height: 1080), music: Bool = false) throws {
        let length = CMTime(seconds: 8, preferredTimescale: 600)
        project.timelines[0].frameSize = frame
        let url = URL(fileURLWithPath: "/dev/null/amv-waveform-\(UUID().uuidString).wav")
        var song = MediaClip(
            name: "Tone.wav", kind: .audio, url: url, duration: length, frameRate: 24, colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        project.clips.append(song)
        project.putOnMusicLayer([song.id])
        let made = project.addShapeLayer(.waveform, to: project.rootTimelineID, duration: length)
        let placed = try #require(made)
        clipID = placed.clipID
        layerID = placed.layerID
        waveID = try #require(project.clipAndLayer(placed.clipID, in: project.rootTimelineID)?.clip.effects.first?.id)
        let channels = music ? WaveformPreview.samples.channels.map { $0 + $0 } : [Self.tone, Self.tone]
        WaveformAudio.shared.store(WaveformAudio.Samples(channels: channels), for: url)
    }

    private static let tone: [Int16] = {
        let rate = WaveformAudio.Samples.rate
        return (0..<Int(rate * 8)).map { index in
            let time = Double(index) / rate
            let level = (5..<7).contains(time) ? 1 : (3..<4).contains(time) ? 0 : 0.05
            return Int16((sin(2 * .pi * 1000 * time) * level * 32_767).rounded())
        }
    }()

    var timelineID: UUID { project.rootTimelineID }
    var key: KeyframeDesignerKey { KeyframeDesignerKey(timelineID: timelineID, clipID: clipID) }

    var sound: WaveformSound? {
        guard let timeline = project.timeline(id: timelineID), let clip = project.clipAndLayer(clipID, in: timelineID)?.clip else { return nil }
        return project.waveformSounds(for: clip, in: timeline)[waveID]
    }

    mutating func edit(_ change: (inout Effect) -> Void) {
        project.editEffect(waveID, ofClip: clipID, in: timelineID, change)
    }
}
