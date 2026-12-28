import AppKit
import Darwin

/// Has the caches give memory back before the system has to ask
/// (`MemoryWatch`): when the app as a whole holds more than half the Mac's
/// memory, and when it isn't being used, for the app that is (F243 in
/// docs/code-review-notes.md).
///
/// Installed at launch, so not in tests, whose process holds what hundreds
/// of them do at once.
@MainActor
final class MemoryKeeper {
    static let shared = MemoryKeeper()

    /// How often what the app holds is looked at. Asking takes the kernel
    /// a few microseconds.
    static let interval: Duration = .seconds(10)
    /// How long the app is hidden, or merely behind another, before its
    /// caches are cut down.
    static let hiddenWait: Duration = .seconds(30)
    static let inactiveWait: Duration = .seconds(300)
    /// What the caches keep of their budgets then: some of what is round
    /// the playhead, so coming back and pressing play starts from it.
    static let idleShare = 0.25

    private let watch: MemoryWatch
    private let limit: UInt64
    private let footprint: () -> UInt64
    private var looking: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []

    init(
        watch: MemoryWatch = .shared, limit: UInt64 = ProcessInfo.processInfo.physicalMemory / 2,
        footprint: @escaping () -> UInt64 = { MemoryKeeper.footprint }
    ) {
        self.watch = watch
        self.limit = limit
        self.footprint = footprint
    }

    func install() {
        guard looking == nil else { return }
        looking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.interval, tolerance: .seconds(5))
                self?.look()
            }
        }
        observe(NSApplication.didHideNotification) { $0.idles(after: Self.hiddenWait) }
        observe(NSApplication.didResignActiveNotification) { $0.idles(after: Self.inactiveWait) }
        observe(NSApplication.didUnhideNotification) { $0.isUsed() }
        observe(NSApplication.didBecomeActiveNotification) { $0.isUsed() }
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (MemoryKeeper) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                act(self)
            }
        })
    }

    /// Looks at what the app holds.
    func look() {
        if footprint() > limit { watch.appHoldsTooMuch() }
    }

    /// Cuts the caches down unless the app is used again within `wait`.
    /// Hiding it takes it from the front as well, whichever is told first:
    /// the shorter wait stands.
    private func idles(after wait: Duration) {
        if idle != nil, wait > Self.hiddenWait { return }
        idle?.cancel()
        idle = Task { [watch] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            watch.relieve(.trim(to: Self.idleShare))
        }
    }

    private func isUsed() {
        idle?.cancel()
        idle = nil
    }

    /// The memory the process holds, as Activity Monitor counts it; 0 when
    /// it can't be read.
    nonisolated static var footprint: UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}
