// SPDX-License-Identifier: MPL-2.0
// VESPER — Thread-Safe Lazy Subsystem Initialization Registry
// Prevents startup work spikes by deferring non-critical modules past first frame.

import Foundation

public enum VesperInitPhase: Int, Comparable, Sendable {
    /// Required before first interactive frame (e.g., settings store, security state).
    case criticalStartup = 0
    /// Deferred immediately after first frame settles (e.g., search index warm-up).
    case postFirstFrame = 1
    /// Initialized strictly on first user demand (e.g., export engine, PDF renderer).
    case onDemand = 2

    public static func < (lhs: VesperInitPhase, rhs: VesperInitPhase) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public final class VesperLazyInitRegistry {
    private struct Entry {
        let phase: VesperInitPhase
        let initializer: () -> AnyObject
        let memoryTeardown: ((AnyObject) -> Void)?
        var instance: AnyObject?
    }

    private let lock = NSRecursiveLock()
    private var entries: [String: Entry] = [:]
    private let deferredQueue = DispatchQueue(label: "org.vesper.perf.lazy-init", qos: .utility)

    public init() {}

    public func register<T: AnyObject>(
        _ identifier: String,
        phase: VesperInitPhase,
        memoryTeardown: ((T) -> Void)? = nil,
        builder: @escaping () -> T
    ) {
        lock.lock()
        defer { lock.unlock() }
        entries[identifier] = Entry(
            phase: phase,
            initializer: { builder() },
            memoryTeardown: memoryTeardown.map { fn in { obj in
                if let typed = obj as? T {
                    fn(typed)
                }
            }},
            instance: nil
        )
    }

    public func resolve<T: AnyObject>(_ identifier: String, as type: T.Type = T.self) -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[identifier] else { return nil }
        if let existing = entry.instance as? T {
            return existing
        }
        let created = entry.initializer()
        entry.instance = created
        entries[identifier] = entry
        return created as? T
    }

    public func isInitialized(_ identifier: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[identifier]?.instance != nil
    }

    /// Warms registered subsystems for a given phase off the main thread.
    public func warmPhase(_ phase: VesperInitPhase, qos: DispatchQoS.QoSClass = .utility) {
        let keys: [String]
        lock.lock()
        keys = entries.compactMap { (key, val) in
            (val.phase == phase && val.instance == nil) ? key : nil
        }
        lock.unlock()

        guard !keys.isEmpty else { return }
        deferredQueue.async(qos: DispatchQoS(qosClass: qos, relativePriority: 0)) { [weak self] in
            guard let self = self else { return }
            for key in keys {
                self.lock.lock()
                if var entry = self.entries[key], entry.instance == nil {
                    entry.instance = entry.initializer()
                    self.entries[key] = entry
                }
                self.lock.unlock()
            }
        }
    }

    /// Releases on-demand cached instances under memory pressure (never tears down critical startup).
    public func handleMemoryPressure(_ level: VesperMemoryPressureLevel) {
        guard level != .normal else { return }
        lock.lock()
        let snapshotKeys = Array(entries.keys)
        var teardowns: [(AnyObject, (AnyObject) -> Void)] = []
        for key in snapshotKeys {
            guard var entry = entries[key], let obj = entry.instance else { continue }
            let shouldRelease = (level == .critical && entry.phase != .criticalStartup)
                || (level == .warning && entry.phase == .onDemand)
            if shouldRelease {
                if let td = entry.memoryTeardown {
                    teardowns.append((obj, td))
                }
                entry.instance = nil
                entries[key] = entry
            }
        }
        lock.unlock()

        for (obj, fn) in teardowns {
            fn(obj)
        }
    }
}
