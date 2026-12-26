// SPDX-License-Identifier: MPL-2.0
// VESPER — Adaptive Thermal, Low Power Mode & Memory Pressure Monitor
// Uses only public Foundation / Dispatch APIs; zero private APIs, zero telemetry.

import Foundation
#if canImport(UIKit)
import UIKit
#endif

public protocol VesperAdaptiveThrottlerDelegate: AnyObject {
    func throttler(_ throttler: VesperAdaptiveThrottler, didUpdateSignals signals: VesperRuntimeSignals)
    func throttler(_ throttler: VesperAdaptiveThrottler, didReceiveMemoryPressure level: VesperMemoryPressureLevel)
}

/// Observes `NSProcessInfoThermalState`, `isLowPowerModeEnabled`, background transitions,
/// and kernel `DispatchSourceMemoryPressure` with debounce hysteresis so A13 does not flap
/// rapidly between modes under transient bursts.
public final class VesperAdaptiveThrottler {
    public weak var delegate: VesperAdaptiveThrottlerDelegate?

    private let lock = NSLock()
    private var currentSignals: VesperRuntimeSignals
    private let monitorQueue = DispatchQueue(label: "org.vesper.perf.monitor", qos: .utility)
    private var memorySource: DispatchSourceMemoryPressure?
    private var notificationTokens: [NSObjectProtocol] = []
    private var pendingEmitWork: DispatchWorkItem?
    private let thermalCooldownInterval: TimeInterval = 3.0

    public init() {
        let info = ProcessInfo.processInfo
        self.currentSignals = VesperRuntimeSignals(
            thermal: VesperThermalLevel(processInfoState: info.thermalState),
            memoryPressure: .normal,
            isLowPowerMode: info.isLowPowerModeEnabled,
            isOnBattery: true,
            isOnCellular: false,
            isAppInBackground: false
        )
    }

    deinit {
        stopMonitoring()
    }

    public func snapshot() -> VesperRuntimeSignals {
        lock.lock()
        defer { lock.unlock() }
        return currentSignals
    }

    public func startMonitoring() {
        stopMonitoring()
        let center = NotificationCenter.default

        let thermalToken = center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleThermalChange()
        }
        let lpmToken = center.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handlePowerStateChange()
        }
        notificationTokens = [thermalToken, lpmToken]

        #if canImport(UIKit)
        let bgToken = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateSignals(immediate: true) { $0.isAppInBackground = true }
        }
        let fgToken = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateSignals(immediate: true) { $0.isAppInBackground = false }
        }
        let memToken = center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleMemoryPressure(.warning)
        }
        notificationTokens.append(contentsOf: [bgToken, fgToken, memToken])
        #endif

        let src = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: monitorQueue
        )
        src.setEventHandler { [weak self] in
            guard let self = self, let event = self.memorySource?.data else { return }
            if event.contains(.critical) {
                self.handleMemoryPressure(.critical)
            } else if event.contains(.warning) {
                self.handleMemoryPressure(.warning)
            } else {
                self.handleMemoryPressure(.normal)
            }
        }
        memorySource = src
        src.resume()
    }

    public func stopMonitoring() {
        let center = NotificationCenter.default
        for token in notificationTokens {
            center.removeObserver(token)
        }
        notificationTokens.removeAll()

        pendingEmitWork?.cancel()
        pendingEmitWork = nil

        memorySource?.cancel()
        memorySource = nil
    }

    public func updateNetworkContext(isOnCellular: Bool, isOnBattery: Bool) {
        updateSignals(immediate: false) { sig in
            sig.isOnCellular = isOnCellular
            sig.isOnBattery = isOnBattery
        }
    }

    private func handleThermalChange() {
        let next = VesperThermalLevel(processInfoState: ProcessInfo.processInfo.thermalState)
        let prev = snapshot().thermal
        // Escalate immediately on heat spikes; debounce cooling recovery to prevent oscillation.
        let immediate = next > prev
        updateSignals(immediate: immediate) { $0.thermal = next }
    }

    private func handlePowerStateChange() {
        let lpm = ProcessInfo.processInfo.isLowPowerModeEnabled
        updateSignals(immediate: true) { $0.isLowPowerMode = lpm }
    }

    private func handleMemoryPressure(_ level: VesperMemoryPressureLevel) {
        // Memory pressure always escalates immediately.
        updateSignals(immediate: level > snapshot().memoryPressure) { $0.memoryPressure = level }
        if level != .normal {
            delegate?.throttler(self, didReceiveMemoryPressure: level)
        }
    }

    private func updateSignals(immediate: Bool, mutate: (inout VesperRuntimeSignals) -> Void) {
        var updated: VesperRuntimeSignals
        lock.lock()
        let before = currentSignals
        mutate(&currentSignals)
        updated = currentSignals
        lock.unlock()

        guard updated != before else { return }

        pendingEmitWork?.cancel()
        if immediate {
            pendingEmitWork = nil
            delegate?.throttler(self, didUpdateSignals: updated)
        } else {
            let item = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.delegate?.throttler(self, didUpdateSignals: self.snapshot())
            }
            pendingEmitWork = item
            monitorQueue.asyncAfter(deadline: .now() + thermalCooldownInterval, execute: item)
        }
    }
}
