import AVFoundation
import CoreAudio

extension AVAudioIONode {
    /// Has the node's engine play out of, or record from, `device`. It stays
    /// where it is if it can't.
    func use(_ device: AudioObjectID) {
        withAudioUnit { unit in
            guard let unit = copy unit else { return }
            var device = device
            AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioObjectID>.size)
            )
        }
    }
}

extension AVAudioPlayerNode {
    /// Plays what is scheduled. An engine can stop between being found
    /// running and this, as when its device is unplugged: nothing is heard
    /// then, and the log says so.
    func playIfRunning() {
        do {
            try playAudio()
        } catch {
            NSLog("A sound couldn't be played: %@", error.localizedDescription)
        }
    }
}
