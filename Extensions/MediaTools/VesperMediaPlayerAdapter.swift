// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper MediaTools — Native AVFoundation + VideoToolbox Player Adapter
// Zero WebKit. Reuses policies from `Extensions/Media/VesperMediaPolicies.swift`.

import Foundation
import AVFoundation

public struct VesperMediaStreamMetadata: Equatable {
    public let assetID: String
    public let title: String
    public let artistOrChannel: String?
    public let durationSeconds: Double
    public let widthPx: Int?
    public let heightPx: Int?
    public let codecName: String?
    public let fileSizeBytes: UInt64?
    public let isVoiceMessage: Bool
}

public enum VesperPlayerGestureAction: Equatable {
    case seekRelative(seconds: Double)
    case adjustVolume(delta: Float)
    case adjustBrightness(delta: Float)
    case togglePlayPause
}

public struct VesperMusicQueueItem: Equatable {
    public let itemID: UInt64
    public let title: String
    public let artist: String?
    public let mediaURL: URL
    public let durationSeconds: Double
}

public final class VesperPlaybackPositionStore {
    private let lock = NSLock()
    private var positions: [String: Double] = [:]
    private let maxEntries: Int

    public init(maxEntries: Int = 512) {
        self.maxEntries = max(32, maxEntries)
    }

    public func savePosition(assetID: String, seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, duration > 10.0 else { return }
        lock.lock(); defer { lock.unlock() }
        // Clear saved resume position near the end of playback (>= 95%).
        if seconds >= duration * 0.95 || seconds < 2.0 {
            positions.removeValue(forKey: assetID)
            return
        }
        if positions.count >= maxEntries && positions[assetID] == nil, let first = positions.keys.first {
            positions.removeValue(forKey: first)
        }
        positions[assetID] = seconds
    }

    public func resumePosition(for assetID: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        return positions[assetID]
    }
}

public final class VesperMusicQueueController {
    public private(set) var items: [VesperMusicQueueItem] = []
    public private(set) var currentIndex: Int = 0
    public var repeatMode: Bool = false

    public init() {}

    public var currentItem: VesperMusicQueueItem? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    public func replaceQueue(with newItems: [VesperMusicQueueItem], startIndex: Int = 0) {
        items = newItems
        currentIndex = max(0, min(startIndex, max(0, newItems.count - 1)))
    }

    public func advanceNext() -> VesperMusicQueueItem? {
        guard !items.isEmpty else { return nil }
        if currentIndex + 1 < items.count {
            currentIndex += 1
            return items[currentIndex]
        }
        if repeatMode {
            currentIndex = 0
            return items[0]
        }
        return nil
    }

    public func advancePrevious() -> VesperMusicQueueItem? {
        guard !items.isEmpty else { return nil }
        if currentIndex > 0 {
            currentIndex -= 1
            return items[currentIndex]
        }
        return items[0]
    }
}

public final class VesperMediaPlayerAdapter {
    public let player: AVPlayer
    public var settings: VesperMediaSettings
    public let positionStore: VesperPlaybackPositionStore
    public let musicQueue: VesperMusicQueueController
    public private(set) var currentAssetID: String?
    public private(set) var currentSpeed: Float = 1.0
    public var voiceBoostEnabled: Bool = false

    public init(settings: VesperMediaSettings = .default,
                positionStore: VesperPlaybackPositionStore = VesperPlaybackPositionStore(),
                musicQueue: VesperMusicQueueController = VesperMusicQueueController()) {
        self.player = AVPlayer()
        self.settings = settings
        self.positionStore = positionStore
        self.musicQueue = musicQueue
        self.player.isMuted = settings.muteByDefault
        self.player.automaticallyWaitsToMinimizeStalling = true
    }

    /// Prepares an `AVPlayerItem` using native VideoToolbox decode preferences
    /// and bounded buffering rules from `VesperMediaPolicyResolver`.
    public func loadMedia(url: URL,
                          assetID: String,
                          isVoiceMessage: Bool = false,
                          thermalSeriousOrCritical: Bool = false,
                          memoryWarning: Bool = false) {
        let effective = settings.clampedForThermalAndMemory(
            thermalSeriousOrCritical: thermalSeriousOrCritical,
            memoryWarning: memoryWarning
        )
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        VesperMediaPolicyResolver.configurePlayerItem(item, settings: effective)
        if isVoiceMessage {
            // Enhanced voice playback: preserve pitch at 1.5x / 2.0x speeds.
            item.audioTimePitchAlgorithm = .timeDomain
        }
        player.replaceCurrentItem(with: item)
        player.isMuted = isVoiceMessage ? false : effective.muteByDefault
        currentAssetID = assetID

        if let resumeSec = positionStore.resumePosition(for: assetID) {
            let target = CMTime(seconds: resumeSec, preferredTimescale: 600)
            player.seek(to: target)
        }
    }

    public func setPlaybackSpeed(_ speed: Float) {
        let clamped = max(0.5, min(2.5, speed))
        currentSpeed = clamped
        if player.timeControlStatus == .playing {
            player.rate = clamped
        }
    }

    public func setQualityPreset(_ preset: VesperMediaQualityPreset) {
        settings.qualityPreset = preset
        if let item = player.currentItem {
            VesperMediaPolicyResolver.configurePlayerItem(item, settings: settings)
        }
    }

    public func saveCurrentPosition(totalDurationSeconds: Double) {
        guard let assetID = currentAssetID else { return }
        let current = CMTimeGetSeconds(player.currentTime())
        positionStore.savePosition(assetID: assetID, seconds: current, duration: totalDurationSeconds)
    }

    public func applyGesture(_ action: VesperPlayerGestureAction) {
        switch action {
        case .togglePlayPause:
            if player.timeControlStatus == .playing {
                player.pause()
            } else {
                player.playImmediately(atRate: currentSpeed)
            }
        case .seekRelative(let seconds):
            let current = CMTimeGetSeconds(player.currentTime())
            let next = max(0.0, current + seconds)
            player.seek(to: CMTime(seconds: next, preferredTimescale: 600))
        case .adjustVolume(let delta):
            player.volume = max(0.0, min(1.0, player.volume + delta))
        case .adjustBrightness:
            // Handled by host UIWindowScene screen controller when available.
            break
        }
    }

    public func handleMemoryWarning() {
        if let item = player.currentItem {
            item.preferredForwardBufferDuration = 2.0
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        }
    }
}
