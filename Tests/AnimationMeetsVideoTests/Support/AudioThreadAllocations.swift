import Darwin
import Foundation
import Synchronization
@testable import AnimationMeetsVideo

/// Counts the memory allocated and freed by the app's own mixing in the
/// audio taps' `process` (F129), on whatever thread runs it, through
/// libmalloc's `malloc_logger` hook, which every allocation in the process
/// calls. The taps mark a thread while it mixes (`AudioTapFaults.mixingKey`),
/// leaving out MediaToolbox's getting of the source audio; only marked
/// threads count. Each allocation's call stack is kept, up to `capacity`
/// of them, to say where it came from.
///
/// Process-wide: the hook and the taps' marking are the whole process's,
/// so a test using it is serialized, and taps of other suites running
/// alongside are counted too. Its callback allocates nothing.
enum AudioThreadAllocations {
    typealias Logger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

    /// What was counted.
    struct Counts {
        /// Whether the hook counted an allocation made on purpose as
        /// counting began: `malloc_logger` is libmalloc's, undocumented,
        /// and a macOS that stopped calling it would count nothing and
        /// pass any test of none.
        var hookCounts: Bool
        var allocations: Int
        var frees: Int
        /// The call stacks of the allocations kept, each as return
        /// addresses, innermost first: the first `capacity / 2`, then one
        /// in every `sampling`, up to `capacity` in all.
        var stacks: [[UInt]]
    }

    static let capacity = 4096
    static let depth = 40
    static let sampling = 256

    private static let allocated = Atomic<Int>(0)
    private static let freed = Atomic<Int>(0)
    private static let kept = Atomic<Int>(0)
    private static let hookCounted = Atomic<Bool>(false)
    nonisolated(unsafe) private static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: capacity * depth)
    nonisolated(unsafe) private static let lengths = UnsafeMutablePointer<Int32>.allocate(capacity: capacity)
    /// The hook there was before, called on from this one. Kept behind a
    /// pointer, not in a `var`, whose exclusivity check allocates on a
    /// thread's first access: inside malloc's hook, without end.
    nonisolated(unsafe) private static let previous = UnsafeMutablePointer<Logger?>.allocate(capacity: 1)
    /// Where the allocation made on purpose is kept.
    nonisolated(unsafe) private static let probe = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 1)

    private static var slot: UnsafeMutablePointer<Logger?> {
        // RTLD_DEFAULT.
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")!
        return symbol.assumingMemoryBound(to: Logger?.self)
    }

    /// libmalloc's own: `MALLOC_LOG_TYPE_ALLOCATE`, `_DEALLOCATE`.
    private static let allocate: UInt32 = 2, deallocate: UInt32 = 4

    private static let logger: Logger = { type, first, second, third, result, skip in
        AudioThreadAllocations.previous.pointee?(type, first, second, third, result, skip)
        guard pthread_getspecific(AudioTapFaults.mixingKey) != nil else { return }
        // A reallocation is both; a free of nil isn't one.
        if type & deallocate != 0, type & allocate == 0 { freed.add(1, ordering: .relaxed) }
        guard type & allocate != 0 else { return }
        // The first half of the room, then every `sampling`th, so a run
        // with many keeps some of each.
        let number = allocated.add(1, ordering: .relaxed).oldValue
        guard number < capacity / 2 || number % sampling == 0 else { return }
        let index = kept.add(1, ordering: .relaxed).oldValue
        guard index < capacity else { return }
        lengths[index] = backtrace(frames + index * depth, Int32(depth))
    }

    /// Counts from now until `stop`.
    static func start() {
        // Every static the callback reads is made now: made lazily in the
        // callback, it would allocate inside malloc's hook.
        _ = (frames, lengths, previous, probe, AudioTapFaults.mixingKey)
        allocated.store(0, ordering: .relaxed)
        freed.store(0, ordering: .relaxed)
        kept.store(0, ordering: .relaxed)
        previous.pointee = slot.pointee
        slot.pointee = logger
        // One allocation on purpose, on a thread marked as mixing, which
        // the hook must see.
        pthread_setspecific(AudioTapFaults.mixingKey, UnsafeRawPointer(bitPattern: 1))
        // Kept where the optimizer can't see it go unused, or it removes
        // the pair, as it did in an optimized build.
        probe.pointee = malloc(64)
        pthread_setspecific(AudioTapFaults.mixingKey, nil)
        free(probe.pointee)
        probe.pointee = nil
        hookCounted.store(allocated.load(ordering: .relaxed) > 0, ordering: .relaxed)
        allocated.store(0, ordering: .relaxed)
        freed.store(0, ordering: .relaxed)
        kept.store(0, ordering: .relaxed)
        AudioTapFaults.markMixing(true)
    }

    @discardableResult
    static func stop() -> Counts {
        AudioTapFaults.markMixing(false)
        slot.pointee = previous.pointee
        let count = min(kept.load(ordering: .relaxed), capacity)
        let stacks = (0..<count).map { index in
            (0..<Int(lengths[index])).map { UInt(bitPattern: frames[index * depth + $0]) }
        }
        return Counts(hookCounts: hookCounted.load(ordering: .relaxed), allocations: allocated.load(ordering: .relaxed), frees: freed.load(ordering: .relaxed), stacks: stacks)
    }

    /// Where an allocation came from: the app's own frames in `stack`,
    /// innermost first, demangled, with their offsets, up to `frames`.
    static func site(of stack: [UInt], frames: Int = 3) -> String {
        let own = stack.compactMap { address -> String? in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let symbol = info.dli_sname else { return nil }
            let name = String(cString: symbol)
            guard name.hasPrefix("$s19AnimationMeetsVideo") else { return nil }
            let offset = info.dli_saddr.map { Int(address) - Int(bitPattern: $0) } ?? 0
            return "\(demangled(name))+\(offset)"
        }
        return own.isEmpty ? "(none of the app's frames)" : own.prefix(frames).joined(separator: " < ")
    }

    /// The symbol names in `stack`, as the linker has them.
    static func symbols(of stack: [UInt]) -> [String] {
        stack.map { address in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let symbol = info.dli_sname else { return "?" }
            return String(cString: symbol)
        }
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?

    private static func demangled(_ name: String) -> String {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle") else { return name }
        let demangle = unsafeBitCast(symbol, to: Demangle.self)
        guard let result = name.withCString({ demangle($0, strlen($0), nil, nil, 0) }) else { return name }
        defer { free(result) }
        return String(cString: result)
            .replacingOccurrences(of: "AnimationMeetsVideo.", with: "")
            .replacingOccurrences(of: "Swift.", with: "")
    }
}
