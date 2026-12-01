// Retimed sound from a compressed file stalling an offline read or export
// (F147 in docs/code-review-notes.md), reproduced with AVFoundation alone:
// one file's sound inserted into a composition, scaled to play faster,
// and read through its time-pitch algorithm by an
// AVAssetReaderAudioMixOutput, or exported. No app code; a passthrough
// tap only when asked. One case a process: a stalled read never returns
// and its reader can't safely be cancelled (F145), so the process exits
// 3 with the read still blocked, 0 when it ended.
//
//     xcrun swiftc -O scripts/retimed-stall-repro.swift -o build/retimed-stall-repro
//     build/retimed-stall-repro <file> [rate=3200] [algo=spectral|varispeed|timedomain]
//         [at=0] [target=2] [from=<s> to=<s>] [lead=<frames>] [tap] [export|export=mov|play] [wait=15]
//
// `rate` is the speed in percent; the clip plays `target` seconds from
// `at` on the timeline, after `lead` frames of the same file at its own
// speed when given. `from` and `to` read part of the timeline. `export`
// writes an M4A, `export=mov` a ProRes 422 movie with LPCM sound (the
// app's preset) instead of reading. `play` plays it in real time through
// an AVPlayer seeked to `from`, for `wait` seconds, silently (`volume=1`
// to hear it), and prints the clock and the frames the tap was handed,
// all and those holding sound: played, a fast stretch of a compressed
// file doesn't stall but goes silent. A test tone, then compressed:
//
//     ffmpeg -f lavfi -i "aevalsrc=0.25*sin(2*PI*440*t)|0.25*sin(2*PI*440*t):s=48000:d=70" \
//         -c:a pcm_f32le tone.wav
//     afconvert -f m4af -d aac -b 192000 tone.wav tone.m4a
//
// A case per process from bash (zsh doesn't split `$case`):
//
//     for c in "rate=3200" "rate=2400" "rate=3200 algo=varispeed" "rate=3200 at=1 target=1.5 from=1.5 to=2.5"; do
//         build/retimed-stall-repro tone.m4a $c wait=8; done
import AVFoundation
import CoreMedia
import Foundation
import MediaToolbox

setvbuf(stdout, nil, _IOLBF, 0)
var options: [String: String] = [:]
for argument in CommandLine.arguments.dropFirst(2) {
    let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
    options[parts[0]] = parts.count > 1 ? parts[1] : "1"
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let rate = Double(options["rate"] ?? "3200")! / 100
let at = Double(options["at"] ?? "0")!
let target = Double(options["target"] ?? "2")!
let algorithm: AVAudioTimePitchAlgorithm = switch options["algo"] ?? "spectral" {
case "varispeed": .varispeed
case "timedomain": .timeDomain
default: .spectral
}
let lead = Int(options["lead"] ?? "0")!
let wait = Double(options["wait"] ?? "15")!

final class Box: @unchecked Sendable {
    var frames = 0, buffers = 0, status = "", tapCalls = 0, tapFrames = 0, prepares = 0, lastTapEnd = -1.0, loudFrames = 0
}
let box = Box()

let asset = AVURLAsset(url: url)
let semaphore = DispatchSemaphore(value: 0)
var sourceTrack: AVAssetTrack!
Task { sourceTrack = try! await asset.loadTracks(withMediaType: .audio).first!; semaphore.signal() }
semaphore.wait()
let composition = AVMutableComposition()
let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
let source = CMTime(seconds: target * rate, preferredTimescale: 48_000)
var place = CMTime(seconds: at, preferredTimescale: 48_000)
if lead > 0 {
    // An unscaled piece of the same file before the stretch.
    let leadTime = CMTime(value: CMTimeValue(lead), timescale: 48_000)
    try! track.insertTimeRange(CMTimeRange(start: .zero, duration: leadTime), of: sourceTrack, at: place)
    place = place + leadTime
}
try! track.insertTimeRange(CMTimeRange(start: .zero, duration: source), of: sourceTrack, at: place)
track.scaleTimeRange(CMTimeRange(start: place, duration: source), toDuration: CMTime(seconds: target, preferredTimescale: 48_000))
let segments = track.segments.map { segment in
    String(format: "%@%.4f–%.4f", segment.isEmpty ? "empty " : "", segment.timeMapping.target.start.seconds, CMTimeRangeGetEnd(segment.timeMapping.target).seconds)
}.joined(separator: ", ")

let parameters = AVMutableAudioMixInputParameters(track: track)
parameters.audioTimePitchAlgorithm = algorithm
if options["tap"] != nil || options["play"] != nil {
    var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passUnretained(box).toOpaque(),
        init: { _, clientInfo, storage in storage.pointee = clientInfo },
        finalize: nil,
        prepare: { tap, _, _ in Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepares += 1 },
        unprepare: nil,
        process: { tap, frameCount, _, bufferList, frameCountOut, flagsOut in
            var range = CMTimeRange()
            let status = MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, &range, frameCountOut)
            let box = Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            box.tapCalls += 1
            if status == noErr { box.tapFrames += Int(frameCountOut.pointee); box.lastTapEnd = CMTimeRangeGetEnd(range).seconds }
            // Frames of buffers holding sound (the tap's format is 32-bit
            // float), to tell sound from silence handed on in time.
            if status == noErr, let data = UnsafeMutableAudioBufferListPointer(bufferList).first?.mData {
                let count = Int(frameCountOut.pointee)
                let samples = data.assumingMemoryBound(to: Float.self)
                if (0..<count).contains(where: { abs(samples[$0]) > 0.01 }) { box.loudFrames += count }
            }
        }
    )
    var tap: MTAudioProcessingTap?
    precondition(MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr)
    parameters.audioTapProcessor = tap
}
let mix = AVMutableAudioMix()
mix.inputParameters = [parameters]
let range: CMTimeRange = if let from = options["from"].flatMap(Double.init), let to = options["to"].flatMap(Double.init) {
    CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000))
} else {
    CMTimeRange(start: .zero, duration: composition.duration)
}

let started = Date()
let done = DispatchSemaphore(value: 0)
if options["play"] != nil {
    // Real-time playback through an AVPlayer, seeked to `from` (0 when
    // not given) and played for `wait` seconds; the tap, which `play`
    // turns on, counts what reaches the output, and the player's clock
    // is sampled every 0.25 s. A stalled playback shows as a clock or a
    // tap count that stops moving.
    let item = AVPlayerItem(asset: composition)
    item.audioMix = mix
    let player = AVPlayer(playerItem: item)
    player.volume = Float(options["volume"].flatMap(Double.init) ?? 0)
    let seekTo = CMTime(seconds: options["from"].flatMap(Double.init) ?? 0, preferredTimescale: 48_000)
    var seeked = false
    player.seek(to: seekTo, toleranceBefore: .zero, toleranceAfter: .zero) { finished in seeked = finished }
    while !seeked, Date().timeIntervalSince(started) < 5 { RunLoop.main.run(until: Date() + 0.01) }
    player.play()
    var clock: [String] = []
    let playStarted = Date()
    while Date().timeIntervalSince(playStarted) < wait {
        RunLoop.main.run(until: Date() + 0.25)
        clock.append(String(format: "%.2f/%d", player.currentTime().seconds, box.tapFrames))
    }
    let status = switch player.timeControlStatus {
    case .playing: "playing"
    case .paused: "paused"
    default: "waiting (\(player.reasonForWaitingToPlay?.rawValue ?? "no reason"))"
    }
    print("clock/tap frames every 0.25 s: \(clock.joined(separator: " "))")
    print(String(
        format: "%@ | seeked %@ to %.4f, %@, item %@ | clock at %.4f, tap %d frames (%d in buffers with sound) to %.4f in %d calls | segments %@",
        options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "),
        seeked ? "yes" : "NO", seekTo.seconds, status, item.status == .failed ? "failed: \(item.error?.localizedDescription ?? "")" : "ok",
        player.currentTime().seconds, box.tapFrames, box.loudFrames, box.lastTapEnd, box.tapCalls, segments
    ))
    exit(0)
} else if options["export"] != nil {
    let movie = options["export"] == "mov"
    let session = AVAssetExportSession(asset: composition, presetName: movie ? AVAssetExportPresetAppleProRes422LPCM : AVAssetExportPresetAppleM4A)!
    session.audioMix = mix
    session.timeRange = range
    let destination = FileManager.default.temporaryDirectory.appending(path: "f147-\(UUID().uuidString).\(movie ? "mov" : "m4a")")
    nonisolated(unsafe) let exporting = session
    Task {
        do {
            try await exporting.export(to: destination, as: movie ? .mov : .m4a)
            box.status = "exported"
        } catch {
            box.status = "export failed: \(error.localizedDescription)"
        }
        try? FileManager.default.removeItem(at: destination)
        done.signal()
    }
} else {
    Thread.detachNewThread {
        let reader = try! AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        ])
        output.audioMix = mix
        reader.add(output)
        reader.timeRange = range
        guard reader.startReading() else { box.status = "no start"; done.signal(); return }
        while let buffer = output.copyNextSampleBuffer() {
            box.frames += CMSampleBufferGetNumSamples(buffer)
            box.buffers += 1
        }
        box.status = reader.status == .completed ? "completed" : "status \(reader.status.rawValue) \(reader.error?.localizedDescription ?? "")"
        done.signal()
    }
}
let ended = done.wait(timeout: .now() + wait) == .success
let tapPart = options["tap"] != nil ? String(format: " | tap prepares %d calls %d frames %d to %.4f", box.prepares, box.tapCalls, box.tapFrames, box.lastTapEnd) : ""
print(String(
    format: "%@ | %@ in %.2f s | read %d frames (%.4f s) in %d buffers of %.4f s expected | segments %@%@",
    options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "),
    ended ? box.status : "STALLED", Date().timeIntervalSince(started), box.frames, Double(box.frames) / 48_000, box.buffers,
    range.duration.seconds, segments, tapPart
))
exit(ended ? 0 : 3)
