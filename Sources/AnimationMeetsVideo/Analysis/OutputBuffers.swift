import AVFoundation
import CoreMedia
import Foundation

/// An asset reader output's buffers, one after another, read on the thread
/// that asks for them.
///
/// `AVAssetReaderOutput.Provider.next()` is written as an async call but
/// blocks the thread it runs on until the next buffer is decoded, as
/// `copyNextSampleBuffer()` did: awaited on Swift's cooperative pool, as
/// many reads at once as the pool has threads stopped every one of them
/// for good (F159 and F252 in docs/code-review-notes.md). Here it runs on
/// the calling thread and nowhere else, so whoever reads chooses the
/// thread, may leave one that never returns behind (`ReaderPull`,
/// `MixReading`), and holds none of the pool's. Call it on
/// `SampleReading`'s queue, or a queue or thread of your own.
///
/// Used by one thread at a time.
final class OutputBuffers {
    typealias Buffer = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
    typealias Provider = AVAssetReaderOutput.Provider<Buffer>

    private let provider: HandedOver<Provider>
    private let thread = CallingThread()

    /// Adds `output` to `reader`, which mustn't have started.
    init(of output: AVAssetReaderOutput, from reader: AVAssetReader) {
        provider = HandedOver(value: reader.outputProvider(for: output))
    }

    /// The next buffer, blocking until it is decoded; nil when there are no
    /// more, whether because the end was reached or because reading stopped,
    /// which the reader's `status` and `error` tell apart. Not to be written
    /// to: the reader may still use its memory.
    func next() -> CMSampleBuffer? {
        nextReady()?.withUnsafeSampleBuffer { HandedOver(value: $0) }.value
    }

    /// `next`, as the writers and other tasks take it.
    func nextReady() -> Buffer? {
        let provider = provider
        // What it throws is the reader's `error` too.
        return try? thread.run { try await provider.value.next() }
    }
}
