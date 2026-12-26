// SPDX-License-Identifier: MPL-2.0
// VESPER — Apple Framework Tuning Policies (A13 Bionic, 4 GB RAM, OLED 60 Hz)
// Covers Metal, VideoToolbox, Accelerate (vImage/vDSP), CoreImage, ImageIO, AVFoundation.

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(CoreImage)
import CoreImage
#endif

public struct VesperMediaGPUTuningConfig: Equatable, Sendable {
    // VideoToolbox
    public let preferHardwareVideoDecode: Bool
    public let allowSoftwareHEVCFallback: Bool
    public let maxVideoDecodeHeightPx: Int

    // ImageIO
    public let maxImageDecodePixelSize: Int
    public let shouldCacheImageImmediately: Bool

    // Metal (A13 GPU — 4 cores)
    public let enableMetalShaderPrewarm: Bool
    public let metalInFlightCommandBuffers: Int
    public let preferHalfFloatTextures: Bool

    // CoreImage
    public let enableCoreImageGPU: Bool
    public let coreImageWorkingColorSpaceLinear: Bool

    // Accelerate (vImage / vDSP SIMD on ARM64 NEON)
    public let enableAccelerateSIMD: Bool

    // AVFoundation
    public let prefersLowPowerAudioBuffering: Bool
    public let preferredAudioIOBufferDurationSec: TimeInterval
    public let disableBackgroundVideoDecoding: Bool

    public static func config(for mode: VesperPerformanceMode) -> VesperMediaGPUTuningConfig {
        switch mode {
        case .performance:
            return VesperMediaGPUTuningConfig(
                preferHardwareVideoDecode: true,
                allowSoftwareHEVCFallback: true,
                maxVideoDecodeHeightPx: 1440,
                maxImageDecodePixelSize: 2048,
                shouldCacheImageImmediately: true,
                enableMetalShaderPrewarm: true,
                metalInFlightCommandBuffers: 3,
                preferHalfFloatTextures: true,
                enableCoreImageGPU: true,
                coreImageWorkingColorSpaceLinear: false,
                enableAccelerateSIMD: true,
                prefersLowPowerAudioBuffering: false,
                preferredAudioIOBufferDurationSec: 0.010,
                disableBackgroundVideoDecoding: true
            )
        case .balanced:
            return VesperMediaGPUTuningConfig(
                preferHardwareVideoDecode: true,
                allowSoftwareHEVCFallback: false,
                maxVideoDecodeHeightPx: 1080,
                maxImageDecodePixelSize: 1600,
                shouldCacheImageImmediately: false,
                enableMetalShaderPrewarm: true,
                metalInFlightCommandBuffers: 2,
                preferHalfFloatTextures: true,
                enableCoreImageGPU: true,
                coreImageWorkingColorSpaceLinear: false,
                enableAccelerateSIMD: true,
                prefersLowPowerAudioBuffering: true,
                preferredAudioIOBufferDurationSec: 0.020,
                disableBackgroundVideoDecoding: true
            )
        case .batterySaver:
            return VesperMediaGPUTuningConfig(
                preferHardwareVideoDecode: true,
                allowSoftwareHEVCFallback: false,
                maxVideoDecodeHeightPx: 720,
                maxImageDecodePixelSize: 1125, // iPhone 11 Pro logical width * 3x
                shouldCacheImageImmediately: false,
                enableMetalShaderPrewarm: false,
                metalInFlightCommandBuffers: 1,
                preferHalfFloatTextures: true,
                enableCoreImageGPU: false,
                coreImageWorkingColorSpaceLinear: false,
                enableAccelerateSIMD: true,
                prefersLowPowerAudioBuffering: true,
                preferredAudioIOBufferDurationSec: 0.040,
                disableBackgroundVideoDecoding: true
            )
        case .ultraLight:
            return VesperMediaGPUTuningConfig(
                preferHardwareVideoDecode: true,
                allowSoftwareHEVCFallback: false,
                maxVideoDecodeHeightPx: 540,
                maxImageDecodePixelSize: 750,
                shouldCacheImageImmediately: false,
                enableMetalShaderPrewarm: false,
                metalInFlightCommandBuffers: 1,
                preferHalfFloatTextures: true,
                enableCoreImageGPU: false,
                coreImageWorkingColorSpaceLinear: false,
                enableAccelerateSIMD: true,
                prefersLowPowerAudioBuffering: true,
                preferredAudioIOBufferDurationSec: 0.060,
                disableBackgroundVideoDecoding: true
            )
        case .thermalProtection:
            return VesperMediaGPUTuningConfig(
                preferHardwareVideoDecode: true,
                allowSoftwareHEVCFallback: false,
                maxVideoDecodeHeightPx: 480,
                maxImageDecodePixelSize: 640,
                shouldCacheImageImmediately: false,
                enableMetalShaderPrewarm: false,
                metalInFlightCommandBuffers: 1,
                preferHalfFloatTextures: true,
                enableCoreImageGPU: false,
                coreImageWorkingColorSpaceLinear: false,
                enableAccelerateSIMD: true,
                prefersLowPowerAudioBuffering: true,
                preferredAudioIOBufferDurationSec: 0.080,
                disableBackgroundVideoDecoding: true
            )
        }
    }

    #if canImport(ImageIO)
    /// Safe downsampling options avoiding full-resolution bitmap allocation spikes on 4 GB RAM.
    public func imageIOThumbnailOptions() -> [CFString: Any] {
        return [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: shouldCacheImageImmediately,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImageDecodePixelSize,
            kCGImageSourceShouldCache: false
        ]
    }
    #endif

    #if canImport(CoreImage)
    /// Creates a bounded `CIContext` option dictionary honoring GPU/thermal mode.
    public func coreImageContextOptions() -> [CIContextOption: Any] {
        var opts: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .priorityRequestLow: !enableCoreImageGPU
        ]
        if !enableCoreImageGPU {
            opts[.useSoftwareRenderer] = true
        }
        if !coreImageWorkingColorSpaceLinear {
            opts[.workingColorSpace] = NSNull()
        }
        return opts
    }
    #endif
}
