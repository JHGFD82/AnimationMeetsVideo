import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Waveforms and spectrograms are kept by file path and forgotten when a
/// file is swapped under the same path. A read under way then was of the
/// old file, and what it brought was stored and kept for the session:
/// the old waveform drawn, and Audio Keys keyframes made from the old
/// sound (code-review-notes.md, F128). It is dropped now.
@MainActor
@Suite struct StaleSoundReadTests {
    private let url = URL(filePath: "/amv-stale-read-\(UUID().uuidString).wav")

    @Test func aSpectrogramReadBeforeTheFileWasSwappedIsDropped() {
        let store = SpectrogramStore()
        let started = store.currentGeneration
        store.invalidateAll()
        store.set(Spectrogram(levels: []), for: url, readIn: started)
        #expect(store.spectrogram(for: url) == nil)

        // One read after is kept.
        store.set(Spectrogram(levels: []), for: url, readIn: store.currentGeneration)
        #expect(store.spectrogram(for: url) != nil)
    }

    @Test func aWaveformReadBeforeTheFileWasSwappedIsDropped() {
        let cache = WaveformCache()
        let started = cache.generation
        cache.invalidateAll()
        cache.store(Waveform(peaks: []), for: url, readIn: started)
        #expect(cache.loadedWaveform(for: url) == nil)

        cache.store(Waveform(peaks: []), for: url, readIn: cache.generation)
        #expect(cache.loadedWaveform(for: url) != nil)
    }
}
