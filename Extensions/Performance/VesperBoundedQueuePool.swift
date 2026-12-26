// SPDX-License-Identifier: MPL-2.0
// VESPER — Bounded GCD Queue Pool with Backpressure & Cancellation
// Prevents thread explosion on A13 (2P + 4E cores, 4 GB RAM).

import Foundation

public enum VesperWorkLane: String, CaseIterable, Sendable {
    case downloads = "downloads"
    case imageDecode = "image-decode"
    case search = "search"
    case indexing = "indexing"
    case export = "export"
}

public final class VesperCancellableWork: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public struct VesperLaneStats: Equatable, Sendable {
    public let lane: VesperWorkLane
    public let inFlight: Int
    public let queued: Int
    public let maxConcurrency: Int
    public let queueCapacity: Int
    public let rejectedCount: Int
}

public final class VesperBoundedQueuePool {
    private final class LaneState {
        let queue: DispatchQueue
        var maxConcurrency: Int
        var queueCapacity: Int
        var qosClass: DispatchQoS.QoSClass
        var inFlight: Int = 0
        var pending: [(VesperCancellableWork, () -> Void)] = []
        var rejectedCount: Int = 0

        init(label: String, maxConcurrency: Int, queueCapacity: Int, qos: DispatchQoS.QoSClass) {
            self.queue = DispatchQueue(
                label: label,
                qos: DispatchQoS(qosClass: qos, relativePriority: 0),
                attributes: .concurrent
            )
            self.maxConcurrency = max(1, maxConcurrency)
            self.queueCapacity = max(4, queueCapacity)
            self.qosClass = qos
        }
    }

    private let lock = NSLock()
    private var lanes: [VesperWorkLane: LaneState] = [:]

    public init() {
        for lane in VesperWorkLane.allCases {
            lanes[lane] = LaneState(
                label: "org.vesper.perf.\(lane.rawValue)",
                maxConcurrency: 2,
                queueCapacity: 32,
                qos: (lane == .imageDecode || lane == .search) ? .userInitiated : .utility
            )
        }
    }

    public func applyConfig(_ config: VesperEffectivePerfConfig) {
        lock.lock()
        lanes[.downloads]?.maxConcurrency = max(1, config.maxConcurrentDownloads)
        lanes[.downloads]?.queueCapacity = max(4, config.queueCapacityPerLane)
        lanes[.downloads]?.qosClass = config.mediaQoS

        lanes[.imageDecode]?.maxConcurrency = max(1, config.maxConcurrentImageDecodes)
        lanes[.imageDecode]?.queueCapacity = max(4, config.queueCapacityPerLane)
        lanes[.imageDecode]?.qosClass = config.mediaQoS

        lanes[.search]?.maxConcurrency = max(1, config.maxConcurrentSearchTasks)
        lanes[.search]?.queueCapacity = max(4, config.queueCapacityPerLane / 2)
        lanes[.search]?.qosClass = .userInitiated

        lanes[.indexing]?.maxConcurrency = config.allowBackgroundIndexing ? 1 : 0
        lanes[.indexing]?.queueCapacity = config.allowBackgroundIndexing ? max(4, config.queueCapacityPerLane / 2) : 0
        lanes[.indexing]?.qosClass = .background

        lanes[.export]?.maxConcurrency = 1
        lanes[.export]?.queueCapacity = 8
        lanes[.export]?.qosClass = config.backgroundQoS
        lock.unlock()

        for lane in VesperWorkLane.allCases {
            drain(lane)
        }
    }

    /// Enqueues a unit of work if bounded capacity permits; returns `false` under backpressure.
    @discardableResult
    public func submit(
        to lane: VesperWorkLane,
        token: VesperCancellableWork = VesperCancellableWork(),
        _ block: @escaping () -> Void
    ) -> Bool {
        lock.lock()
        guard let state = lanes[lane] else {
            lock.unlock()
            return false
        }
        if state.queueCapacity <= 0 || state.pending.count >= state.queueCapacity {
            state.rejectedCount += 1
            lock.unlock()
            return false
        }
        state.pending.append((token, block))
        lock.unlock()

        drain(lane)
        return true
    }

    /// Drops queued (not yet started) work on a lane under memory/thermal pressure.
    public func cancelQueued(on lane: VesperWorkLane) -> Int {
        lock.lock()
        guard let state = lanes[lane] else {
            lock.unlock()
            return 0
        }
        let dropped = state.pending
        state.pending.removeAll()
        lock.unlock()

        for (token, _) in dropped {
            token.cancel()
        }
        return dropped.count
    }

    public func stats(for lane: VesperWorkLane) -> VesperLaneStats? {
        lock.lock()
        defer { lock.unlock() }
        guard let state = lanes[lane] else { return nil }
        return VesperLaneStats(
            lane: lane,
            inFlight: state.inFlight,
            queued: state.pending.count,
            maxConcurrency: state.maxConcurrency,
            queueCapacity: state.queueCapacity,
            rejectedCount: state.rejectedCount
        )
    }

    private func drain(_ lane: VesperWorkLane) {
        while true {
            var nextWork: (VesperCancellableWork, () -> Void, DispatchQueue, DispatchQoS.QoSClass)?
            lock.lock()
            guard let state = lanes[lane],
                  state.maxConcurrency > 0,
                  state.inFlight < state.maxConcurrency,
                  !state.pending.isEmpty else {
                lock.unlock()
                return
            }
            let (token, block) = state.pending.removeFirst()
            if token.isCancelled {
                lock.unlock()
                continue
            }
            state.inFlight += 1
            nextWork = (token, block, state.queue, state.qosClass)
            lock.unlock()

            guard let work = nextWork else { return }
            let qos = DispatchQoS(qosClass: work.3, relativePriority: 0)
            work.2.async(qos: qos) { [weak self] in
                if !work.0.isCancelled {
                    work.1()
                }
                guard let self = self else { return }
                self.lock.lock()
                if let st = self.lanes[lane], st.inFlight > 0 {
                    st.inFlight -= 1
                }
                self.lock.unlock()
                self.drain(lane)
            }
        }
    }
}
