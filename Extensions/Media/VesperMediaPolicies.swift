// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Media — Streaming Video, Hardware VideoToolbox, Gallery, Cache & Editor Policies

import Foundation
import AVFoundation

public enum VesperVideoCodecPreference: String, Codable, CaseIterable {
    case auto = "auto"
    case h264 = "h264"
    case hevc = "hevc"
}

public enum VesperMediaQualityPreset: String, Codable, CaseIterable {
    case dataSaver = "data_saver"       // 480p max, aggressive prefetch off
    case balanced = "balanced"          // 720p max
    case high = "high"                  // 1080p max (A13 native sweet spot)
    case original = "original"          // Uncapped when thermal/battery allow
}

public struct VesperMediaSettings: Codable, Equatable {
    public var streamingEnabled: Bool
    public var hardwareDecodingPreferred: Bool  // VideoToolbox on A13 Bionic
    public var preferredCodec: VesperVideoCodecPreference
    public var qualityPreset: VesperMediaQualityPreset
    public var autoplayVideosOnWiFi: Bool
    public var autoplayVideosOnCellular: Bool
    public var autoplayGIFs: Bool
    public var muteByDefault: Bool
    public var playbackSpeedSteps: [Double]
    public var defaultPlaybackSpeed: Double
    public var backgroundAudioEnabled: Bool
    public var pictureInPictureEnabled: Bool
    public var galleryPreloadNeighborCount: Int
    public var imageMaxDimensionPx: Int         // Caps decoded bitmap RAM for 4 GB A13
    public var mediaCacheLimitMB: Int           // Bounded local media cache
    public var autoPurgeUnusedDays: Int
    public var preserveOriginalOnExport: Bool
    public var stripEXIFMetadataOnSend: Bool    // Privacy default: strip GPS/camera EXIF
    public var defaultImageCompressionQuality: Double
    public var maxConcurrentDownloads: Int

    public static let `default` = VesperMediaSettings(
        streamingEnabled: true,
        hardwareDecodingPreferred: true,
        preferredCodec: .auto,
        qualityPreset: .high,
        autoplayVideosOnWiFi: true,
        autoplayVideosOnCellular: false,
        autoplayGIFs: true,
        muteByDefault: true,
        playbackSpeedSteps: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0],
        defaultPlaybackSpeed: 1.0,
        backgroundAudioEnabled: true,
        pictureInPictureEnabled: true,
        galleryPreloadNeighborCount: 1,
        imageMaxDimensionPx: 2048,
        mediaCacheLimitMB: 512,
        autoPurgeUnusedDays: 14,
        preserveOriginalOnExport: false,
        stripEXIFMetadataOnSend: true,
        defaultImageCompressionQuality: 0.85,
        maxConcurrentDownloads: 3
    )

    public static let ultraLight = VesperMediaSettings(
        streamingEnabled: true,
        hardwareDecodingPreferred: true,
        preferredCodec: .h264,
        qualityPreset: .dataSaver,
        autoplayVideosOnWiFi: false,
        autoplayVideosOnCellular: false,
        autoplayGIFs: false,
        muteByDefault: true,
        playbackSpeedSteps: [1.0, 1.5, 2.0],
        defaultPlaybackSpeed: 1.0,
        backgroundAudioEnabled: false,
        pictureInPictureEnabled: false,
        galleryPreloadNeighborCount: 0,
        imageMaxDimensionPx: 1280,
        mediaCacheLimitMB: 128,
        autoPurgeUnusedDays: 3,
        preserveOriginalOnExport: false,
        stripEXIFMetadataOnSend: true,
        defaultImageCompressionQuality: 0.70,
        maxConcurrentDownloads: 1
    )

    public func clampedForThermalAndMemory(thermalSeriousOrCritical: Bool,
                                           memoryWarning: Bool) -> VesperMediaSettings {
        var copy = self
        if thermalSeriousOrCritical {
            copy.autoplayVideosOnWiFi = false
            copy.autoplayVideosOnCellular = false
            copy.autoplayGIFs = false
            copy.galleryPreloadNeighborCount = 0
            copy.maxConcurrentDownloads = 1
            if copy.qualityPreset == .original || copy.qualityPreset == .high {
                copy.qualityPreset = .balanced
            }
        }
        if memoryWarning {
            copy.galleryPreloadNeighborCount = 0
            copy.imageMaxDimensionPx = min(copy.imageMaxDimensionPx, 1024)
            copy.mediaCacheLimitMB = min(copy.mediaCacheLimitMB, 128)
            copy.maxConcurrentDownloads = 1
        }
        return copy
    }
}

public struct VesperMediaEditSpec: Equatable {
    public var cropNormalizedRect: CGRect?   // 0..1 normalized coordinates
    public var rotationQuarterTurns: Int     // 0, 1, 2, 3
    public var stripMetadata: Bool
    public var outputJPEGQuality: Double
    public var maxOutputEdgePx: Int

    public init(cropNormalizedRect: CGRect? = nil,
                rotationQuarterTurns: Int = 0,
                stripMetadata: Bool = true,
                outputJPEGQuality: Double = 0.85,
                maxOutputEdgePx: Int = 2048) {
        self.cropNormalizedRect = cropNormalizedRect
        self.rotationQuarterTurns = ((rotationQuarterTurns % 4) + 4) % 4
        self.stripMetadata = stripMetadata
        self.outputJPEGQuality = max(0.3, min(1.0, outputJPEGQuality))
        self.maxOutputEdgePx = max(256, min(4096, maxOutputEdgePx))
    }
}

public enum VesperMediaPolicyResolver {
    public static func maxVerticalResolutionPx(for preset: VesperMediaQualityPreset) -> Int {
        switch preset {
        case .dataSaver: return 480
        case .balanced: return 720
        case .high: return 1080
        case .original: return 4320
        }
    }

    public static func preferredBufferDurationSeconds(for preset: VesperMediaQualityPreset,
                                                      streaming: Bool) -> TimeInterval {
        guard streaming else { return 0.0 }
        switch preset {
        case .dataSaver: return 4.0
        case .balanced: return 6.0
        case .high: return 8.0
        case .original: return 10.0
        }
    }

    public static func preferredPeakBitRateBps(for preset: VesperMediaQualityPreset) -> Double {
        switch preset {
        case .dataSaver: return 1_200_000
        case .balanced: return 2_800_000
        case .high: return 6_000_000
        case .original: return 0 // Uncapped
        }
    }

    /// Configures an `AVPlayerItem` for low-latency streaming and bounded RAM usage.
    public static func configurePlayerItem(_ item: AVPlayerItem,
                                           settings: VesperMediaSettings) {
        item.preferredForwardBufferDuration = preferredBufferDurationSeconds(
            for: settings.qualityPreset,
            streaming: settings.streamingEnabled
        )
        item.preferredPeakBitRate = preferredPeakBitRateBps(for: settings.qualityPreset)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
    }
}
