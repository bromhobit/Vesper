// SPDX-License-Identifier: GPL-2.0-or-later
// VesperMediaCacheScreen — Native 60 FPS Photo & Video Cache Viewer powered by RustCore (`vesper-media`).
//
// Scans Postbox's media cache directories inside the active App Group (`group.<bundleID>`),
// deduplicates hardlinked `_partial` pairs by inode, classifies extensionless media files via
// Rust `vesper_media_inspect_json` (JPEG/PNG/WebP/GIF/MP4/MOV), and renders a 3-column grid
// with pinch-to-zoom photo preview, hardware VideoToolbox `AVPlayerViewController` playback,
// Share/Save export, and memory-warning cache eviction. Zero WebKit imports.

import Foundation
import UIKit
import AVFoundation
import AVKit
import ImageIO
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import FFMpegBinding

private enum VesperFFMpegHelper {
    static let initializeOnce: Void = {
        FFMpegGlobals.initializeGlobals()
    }()

    static func ensureInitialized() {
        _ = self.initializeOnce
    }

    struct VideoProbeResult: Sendable {
        let hasVideoStream: Bool
        let hasAudioStream: Bool
        let videoStreamIndex: Int32
        let codecId: Int32
        let requiresSoftwareDecoder: Bool
        let durationSeconds: Double
        let width: Int
        let height: Int
    }

    static func probe(path: String) -> VideoProbeResult {
        return autoreleasepool {
            self.ensureInitialized()
            let fmt = FFMpegAVFormatContext()
            guard fmt.openInput(withDirectFilePath: path), fmt.findStreamInfo() else {
                return VideoProbeResult(
                    hasVideoStream: false,
                    hasAudioStream: false,
                    videoStreamIndex: -1,
                    codecId: 0,
                    requiresSoftwareDecoder: false,
                    durationSeconds: 0.0,
                    width: 0,
                    height: 0
                )
            }
            let audioStreams = fmt.streamIndices(for: FFMpegAVFormatStreamTypeAudio)
            let hasAudio = !audioStreams.isEmpty
            var chosenIndex: Int32 = -1
            var chosenCodecId: Int32 = 0
            var width = 0
            var height = 0

            for num in fmt.streamIndices(for: FFMpegAVFormatStreamTypeVideo) {
                let idx = num.int32Value
                if fmt.isAttachedPic(atStreamIndex: idx) {
                    continue
                }
                chosenIndex = idx
                chosenCodecId = fmt.codecId(atStreamIndex: idx)
                let metrics = fmt.metricsForStream(at: idx)
                width = Int(metrics.width)
                height = Int(metrics.height)
                break
            }

            guard chosenIndex >= 0 else {
                return VideoProbeResult(
                    hasVideoStream: false,
                    hasAudioStream: hasAudio,
                    videoStreamIndex: -1,
                    codecId: 0,
                    requiresSoftwareDecoder: false,
                    durationSeconds: max(0.0, fmt.duration()),
                    width: 0,
                    height: 0
                )
            }

            let needsSW = (chosenCodecId != FFMpegCodecIdH264 &&
                           chosenCodecId != FFMpegCodecIdHEVC &&
                           chosenCodecId != FFMpegCodecIdMPEG4)
            let rawDur = fmt.duration()
            let dur = rawDur.isFinite && rawDur > 0.0 ? rawDur : 0.0
            return VideoProbeResult(
                hasVideoStream: true,
                hasAudioStream: hasAudio,
                videoStreamIndex: chosenIndex,
                codecId: chosenCodecId,
                requiresSoftwareDecoder: needsSW,
                durationSeconds: dur,
                width: width,
                height: height
            )
        }
    }

    static func codecBadge(for codecId: Int32) -> String? {
        if codecId == FFMpegCodecIdAV1 { return "AV1" }
        if codecId == FFMpegCodecIdVP9 { return "VP9" }
        if codecId == FFMpegCodecIdVP8 { return "VP8" }
        if codecId != FFMpegCodecIdH264 && codecId != FFMpegCodecIdHEVC && codecId != FFMpegCodecIdMPEG4 {
            return "SW"
        }
        return nil
    }

    static func decodeFirstFrame(path: String, maxDimension: CGFloat) -> UIImage? {
        return autoreleasepool {
            self.ensureInitialized()
            let fmt = FFMpegAVFormatContext()
            guard fmt.openInput(withDirectFilePath: path), fmt.findStreamInfo() else {
                return nil
            }
            var videoIndex: Int32 = -1
            var codecId: Int32 = 0
            for num in fmt.streamIndices(for: FFMpegAVFormatStreamTypeVideo) {
                let idx = num.int32Value
                if fmt.isAttachedPic(atStreamIndex: idx) {
                    continue
                }
                videoIndex = idx
                codecId = fmt.codecId(atStreamIndex: idx)
                break
            }
            guard videoIndex >= 0,
                  let codec = FFMpegAVCodec.find(forId: codecId, preferHardwareAccelerationCapable: false) else {
                return nil
            }
            let ctx = FFMpegAVCodecContext(codec: codec)
            guard fmt.codecParams(atStreamIndex: videoIndex, to: ctx), ctx.open() else {
                return nil
            }
            let metrics = fmt.metricsForStream(at: videoIndex)
            let packet = FFMpegPacket()
            let frame = FFMpegAVFrame()

            var attempts = 0
            while attempts < 120 && fmt.readFrame(into: packet) {
                if packet.streamIndex != videoIndex {
                    continue
                }
                attempts += 1
                let sendRes = packet.send(toDecoder: ctx)
                if sendRes < 0 {
                    continue
                }
                let recv = ctx.receive(into: frame)
                if recv == .success {
                    if let cgImg = self.makeCGImage(from: frame, maxDimension: maxDimension, rotationAngle: metrics.rotationAngle) {
                        return UIImage(cgImage: cgImg)
                    }
                }
            }
            _ = ctx.sendEnd()
            if ctx.receive(into: frame) == .success {
                if let cgImg = self.makeCGImage(from: frame, maxDimension: maxDimension, rotationAngle: metrics.rotationAngle) {
                    return UIImage(cgImage: cgImg)
                }
            }
            return nil
        }
    }

    /// Converts YUV420P / YUVA420P `FFMpegAVFrame` planes to an upright RGBA `CGImage`
    /// (with optional downscale step for thumbnails). Safe bounds-checked indexing only.
    static func makeCGImage(from frame: FFMpegAVFrame, maxDimension: CGFloat, rotationAngle: Double) -> CGImage? {
        let fmt = frame.pixelFormat
        guard fmt == .YUV || fmt == .YUVA else {
            return nil
        }
        let srcW = Int(frame.width)
        let srcH = Int(frame.height)
        guard srcW > 0, srcH > 0,
              let yPlane = frame.data[0],
              let uPlane = frame.data[1],
              let vPlane = frame.data[2] else {
            return nil
        }
        let yStride = Int(frame.lineSize[0])
        let uStride = Int(frame.lineSize[1])
        let vStride = Int(frame.lineSize[2])
        guard yStride >= srcW, uStride >= (srcW + 1) / 2, vStride >= (srcW + 1) / 2 else {
            return nil
        }

        let maxSide = CGFloat(max(srcW, srcH))
        let scale: Int
        if maxDimension > 0.0 && maxSide > maxDimension {
            scale = max(1, Int(ceil(maxSide / maxDimension)))
        } else {
            scale = 1
        }
        let dstW = max(1, srcW / scale)
        let dstH = max(1, srcH / scale)
        let fullRange = (frame.colorRange == .full)

        var yuvBuffer: [UInt8] = [UInt8](repeating: 255, count: dstW * dstH * 4)
        yuvBuffer.withUnsafeMutableBytes { rawBuf in
            guard let dst = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return
            }
            for dy in 0..<dstH {
                let sy = min(srcH - 1, dy * scale)
                let yRow = yPlane.advanced(by: sy * yStride)
                let chromaY = sy >> 1
                let uRow = uPlane.advanced(by: chromaY * uStride)
                let vRow = vPlane.advanced(by: chromaY * vStride)
                let dstRow = dst.advanced(by: dy * dstW * 4)

                for dx in 0..<dstW {
                    let sx = min(srcW - 1, dx * scale)
                    let chromaX = sx >> 1
                    let yRaw = Int(yRow[sx])
                    let uVal = Int(uRow[chromaX]) - 128
                    let vVal = Int(vRow[chromaX]) - 128

                    let r: Int
                    let g: Int
                    let b: Int
                    if fullRange {
                        r = (256 * yRaw + 359 * vVal) >> 8
                        g = (256 * yRaw - 88 * uVal - 183 * vVal) >> 8
                        b = (256 * yRaw + 454 * uVal) >> 8
                    } else {
                        let c = max(0, yRaw - 16)
                        r = (298 * c + 409 * vVal + 128) >> 8
                        g = (298 * c - 100 * uVal - 208 * vVal + 128) >> 8
                        b = (298 * c + 516 * uVal + 128) >> 8
                    }

                    let out = dx * 4
                    dstRow[out] = UInt8(clamping: r)
                    dstRow[out + 1] = UInt8(clamping: g)
                    dstRow[out + 2] = UInt8(clamping: b)
                    dstRow[out + 3] = 255
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let provider = CGDataProvider(data: Data(yuvBuffer) as CFData),
              let cg = CGImage(
                  width: dstW,
                  height: dstH,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: dstW * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        let degrees = Int((rotationAngle * 180.0 / Double.pi).rounded()) % 360
        let normalizedDeg = (degrees + 360) % 360
        if normalizedDeg == 0 {
            return cg
        }
        return self.rotateCGImage(cg, degrees: normalizedDeg) ?? cg
    }

    private static func rotateCGImage(_ cg: CGImage, degrees: Int) -> CGImage? {
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let swap = (degrees == 90 || degrees == 270)
        let canvasW = Int(swap ? h : w)
        let canvasH = Int(swap ? w : h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: canvasW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        ctx.translateBy(x: CGFloat(canvasW) * 0.5, y: CGFloat(canvasH) * 0.5)
        ctx.rotate(by: -CGFloat(degrees) * .pi / 180.0)
        ctx.draw(cg, in: CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h))
        return ctx.makeImage()
    }
}

private final class VesperFFMpegPlayerViewController: UIViewController {
    private let fileURL: URL
    private let codecLabelText: String
    private let hasAudioTrack: Bool
    private let imageView = UIImageView()
    private let playPauseButton = UIButton(type: .system)
    private let slider = UISlider()
    private let timeLabel = UILabel()
    private let controlsBar = UIView()
    private var audioPlayer: AVPlayer?
    private let decodeQueue = DispatchQueue(label: "org.vesper.ffmpeg.player", qos: .userInteractive)
    private let stateLock = NSLock()
    private var isDismissing: Bool = false
    private var isPaused: Bool = false
    private var isScrubbing: Bool = false
    private var pendingSeekSeconds: Double?
    private var totalDuration: Double = 0.0
    private var currentPosition: Double = 0.0
    private var audioClockSnapshot: (playing: Bool, seconds: Double) = (false, 0.0)
    private let frameInFlight = DispatchSemaphore(value: 1)

    init(fileURL: URL, codecBadge: String, hasAudio: Bool, durationSeconds: Double) {
        self.fileURL = fileURL
        self.codecLabelText = codecBadge
        self.hasAudioTrack = hasAudio
        self.totalDuration = max(0.0, durationSeconds)
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool {
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .black

        self.imageView.contentMode = .scaleAspectFit
        self.imageView.backgroundColor = .black
        self.imageView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.imageView)

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = UIColor.white.withAlphaComponent(0.92)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addTarget(self, action: #selector(self.closeTapped), for: .touchUpInside)
        self.view.addSubview(closeButton)

        let shareButton = UIButton(type: .system)
        shareButton.setImage(UIImage(systemName: "square.and.arrow.up"), for: .normal)
        shareButton.tintColor = UIColor.white.withAlphaComponent(0.92)
        shareButton.translatesAutoresizingMaskIntoConstraints = false
        shareButton.addTarget(self, action: #selector(self.shareTapped), for: .touchUpInside)
        self.view.addSubview(shareButton)

        let badge = UILabel()
        badge.text = " \(self.codecLabelText) • FFmpeg "
        badge.font = UIFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        badge.textColor = .white
        badge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        badge.layer.cornerRadius = 6.0
        badge.clipsToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(badge)

        self.controlsBar.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        self.controlsBar.layer.cornerRadius = 12.0
        self.controlsBar.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.controlsBar)

        self.playPauseButton.setImage(UIImage(systemName: "pause.fill"), for: .normal)
        self.playPauseButton.tintColor = .white
        self.playPauseButton.translatesAutoresizingMaskIntoConstraints = false
        self.playPauseButton.addTarget(self, action: #selector(self.togglePlayPause), for: .touchUpInside)
        self.controlsBar.addSubview(self.playPauseButton)

        self.slider.minimumValue = 0.0
        self.slider.maximumValue = Float(max(1.0, self.totalDuration))
        self.slider.value = 0.0
        self.slider.tintColor = .white
        self.slider.translatesAutoresizingMaskIntoConstraints = false
        self.slider.addTarget(self, action: #selector(self.sliderTouchDown), for: .touchDown)
        self.slider.addTarget(self, action: #selector(self.sliderChanged), for: .valueChanged)
        self.slider.addTarget(self, action: #selector(self.sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        self.controlsBar.addSubview(self.slider)

        self.timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)
        self.timeLabel.textColor = UIColor(white: 0.9, alpha: 1.0)
        self.timeLabel.text = Self.formatTime(0.0, total: self.totalDuration)
        self.timeLabel.translatesAutoresizingMaskIntoConstraints = false
        self.controlsBar.addSubview(self.timeLabel)

        NSLayoutConstraint.activate([
            self.imageView.topAnchor.constraint(equalTo: self.view.topAnchor),
            self.imageView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.imageView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.imageView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),

            closeButton.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 12.0),
            closeButton.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 16.0),
            closeButton.widthAnchor.constraint(equalToConstant: 36.0),
            closeButton.heightAnchor.constraint(equalToConstant: 36.0),

            badge.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            badge.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            badge.heightAnchor.constraint(equalToConstant: 24.0),

            shareButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            shareButton.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -16.0),
            shareButton.widthAnchor.constraint(equalToConstant: 36.0),
            shareButton.heightAnchor.constraint(equalToConstant: 36.0),

            self.controlsBar.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 16.0),
            self.controlsBar.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -16.0),
            self.controlsBar.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor, constant: -14.0),
            self.controlsBar.heightAnchor.constraint(equalToConstant: 52.0),

            self.playPauseButton.leadingAnchor.constraint(equalTo: self.controlsBar.leadingAnchor, constant: 12.0),
            self.playPauseButton.centerYAnchor.constraint(equalTo: self.controlsBar.centerYAnchor),
            self.playPauseButton.widthAnchor.constraint(equalToConstant: 32.0),
            self.playPauseButton.heightAnchor.constraint(equalToConstant: 32.0),

            self.slider.leadingAnchor.constraint(equalTo: self.playPauseButton.trailingAnchor, constant: 10.0),
            self.slider.centerYAnchor.constraint(equalTo: self.controlsBar.centerYAnchor),
            self.slider.trailingAnchor.constraint(equalTo: self.timeLabel.leadingAnchor, constant: -10.0),

            self.timeLabel.trailingAnchor.constraint(equalTo: self.controlsBar.trailingAnchor, constant: -12.0),
            self.timeLabel.centerYAnchor.constraint(equalTo: self.controlsBar.centerYAnchor),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.toggleControls))
        self.view.addGestureRecognizer(tap)

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        if self.hasAudioTrack {
            let p = AVPlayer(url: self.fileURL)
            p.actionAtItemEnd = .none
            self.audioPlayer = p
            p.play()
        }
        self.startDecodeLoop()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.stateLock.lock()
        self.isDismissing = true
        self.stateLock.unlock()
        self.audioPlayer?.pause()
        self.audioPlayer = nil
    }

    @objc private func closeTapped() {
        self.dismiss(animated: true)
    }

    @objc private func shareTapped() {
        let activity = UIActivityViewController(activityItems: [self.fileURL], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = self.view
            pop.sourceRect = CGRect(x: self.view.bounds.midX, y: 40.0, width: 1.0, height: 1.0)
        }
        self.present(activity, animated: true)
    }

    @objc private func toggleControls() {
        let target: CGFloat = self.controlsBar.alpha > 0.5 ? 0.0 : 1.0
        UIView.animate(withDuration: 0.2) {
            self.controlsBar.alpha = target
        }
    }

    @objc private func togglePlayPause() {
        self.stateLock.lock()
        self.isPaused.toggle()
        let paused = self.isPaused
        self.stateLock.unlock()
        let iconName = paused ? "play.fill" : "pause.fill"
        self.playPauseButton.setImage(UIImage(systemName: iconName), for: .normal)
        if paused {
            self.audioPlayer?.pause()
        } else {
            self.audioPlayer?.play()
        }
    }

    @objc private func sliderTouchDown() {
        self.stateLock.lock()
        self.isScrubbing = true
        self.stateLock.unlock()
    }

    @objc private func sliderChanged() {
        self.timeLabel.text = Self.formatTime(Double(self.slider.value), total: self.totalDuration)
    }

    @objc private func sliderTouchUp() {
        let target = Double(self.slider.value)
        self.stateLock.lock()
        self.isScrubbing = false
        self.pendingSeekSeconds = target
        self.stateLock.unlock()
        if let ap = self.audioPlayer {
            ap.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func startDecodeLoop() {
        let path = self.fileURL.path
        let audioRef = self.audioPlayer
        self.decodeQueue.async { [weak self] in
            VesperFFMpegHelper.ensureInitialized()
            let fmt = FFMpegAVFormatContext()
            guard fmt.openInput(withDirectFilePath: path), fmt.findStreamInfo() else {
                return
            }
            var videoIndex: Int32 = -1
            var codecId: Int32 = 0
            for num in fmt.streamIndices(for: FFMpegAVFormatStreamTypeVideo) {
                let idx = num.int32Value
                if fmt.isAttachedPic(atStreamIndex: idx) {
                    continue
                }
                videoIndex = idx
                codecId = fmt.codecId(atStreamIndex: idx)
                break
            }
            guard videoIndex >= 0,
                  let codec = FFMpegAVCodec.find(forId: codecId, preferHardwareAccelerationCapable: false) else {
                return
            }
            let ctx = FFMpegAVCodecContext(codec: codec)
            guard fmt.codecParams(atStreamIndex: videoIndex, to: ctx), ctx.open() else {
                return
            }

            let metrics = fmt.metricsForStream(at: videoIndex)
            let ft = fmt.fpsAndTimebase(forStreamIndex: videoIndex, defaultTimeBase: CMTime(value: 1, timescale: 30000))
            let fpsVal = ft.fps.seconds > 0.0 ? ft.fps.seconds : (1.0 / 30.0)
            let clampedFrameInterval = min(0.1, max(1.0 / 60.0, fpsVal > 0.5 ? (1.0 / min(60.0, max(10.0, fpsVal))) : fpsVal))
            let streamIndex = videoIndex
            let tbSec = (ft.timebase.seconds.isFinite && ft.timebase.seconds > 0.0) ? ft.timebase.seconds : (1.0 / 30000.0)
            let streamDur = fmt.duration()
            let totalDur = (streamDur.isFinite && streamDur > 0.0) ? streamDur : 0.0

            let packet = FFMpegPacket()
            let frame = FFMpegAVFrame()
            var wallOrigin = CACurrentMediaTime()
            var firstPtsSec: Double?
            var lastPtsSec: Double?
            let streamStartRaw = fmt.startTime(atStreamIndex: streamIndex)
            let streamStartSec = (streamStartRaw != Int64.min && streamStartRaw > 0) ? Double(streamStartRaw) * tbSec : 0.0

            DispatchQueue.main.async { [weak self] in
                guard let strongSelf = self else { return }
                if totalDur > 0.0 {
                    strongSelf.totalDuration = totalDur
                    strongSelf.slider.maximumValue = Float(totalDur)
                }
            }

            func interruptibleSleep(seconds: Double, owner: VesperFFMpegPlayerViewController) -> Bool {
                var remaining = seconds
                while remaining > 0.0 {
                    owner.stateLock.lock()
                    let abort = owner.isDismissing || owner.isPaused || owner.pendingSeekSeconds != nil
                    owner.stateLock.unlock()
                    if abort {
                        return false
                    }
                    let step = min(0.02, remaining)
                    Thread.sleep(forTimeInterval: step)
                    remaining -= step
                }
                return true
            }

            while true {
                guard let strongSelf = self else { return }
                strongSelf.stateLock.lock()
                let stop = strongSelf.isDismissing
                let paused = strongSelf.isPaused
                let seekReq = strongSelf.pendingSeekSeconds
                strongSelf.pendingSeekSeconds = nil
                let scrubbing = strongSelf.isScrubbing
                strongSelf.stateLock.unlock()

                if stop {
                    return
                }
                if let targetSec = seekReq {
                        let targetPts = Int64(targetSec / tbSec)
                        fmt.seekFrame(forStreamIndex: videoIndex, pts: targetPts, positionOnKeyframe: true)
                        ctx.flushBuffers()
                        firstPtsSec = nil
                        lastPtsSec = nil
                        wallOrigin = CACurrentMediaTime()
                        strongSelf.stateLock.lock()
                        strongSelf.audioClockSnapshot = (false, targetSec)
                        strongSelf.stateLock.unlock()
                }
                if paused {
                    Thread.sleep(forTimeInterval: 0.04)
                    wallOrigin += 0.04
                    continue
                }

                if !fmt.readFrame(into: packet) {
                    // Loop smoothly from the beginning.
                    fmt.seekFrame(forStreamIndex: videoIndex, pts: 0, positionOnKeyframe: true)
                    ctx.flushBuffers()
                    firstPtsSec = nil
                    lastPtsSec = nil
                    wallOrigin = CACurrentMediaTime()
                    if let ap = audioRef {
                        DispatchQueue.main.async {
                            ap.seek(to: .zero)
                            ap.play()
                        }
                    }
                    strongSelf.stateLock.lock()
                    strongSelf.audioClockSnapshot = (false, 0.0)
                    strongSelf.stateLock.unlock()
                    Thread.sleep(forTimeInterval: 0.02)
                    continue
                }
                if packet.streamIndex != videoIndex {
                    continue
                }
                if packet.send(toDecoder: ctx) < 0 {
                    continue
                }

                while ctx.receive(into: frame) == .success {
                    guard let alive = self else { return }
                    let shouldExit = autoreleasepool { () -> Bool in
                        alive.stateLock.lock()
                        let shouldStop = alive.isDismissing
                        let clockSnap = alive.audioClockSnapshot
                        alive.stateLock.unlock()
                        if shouldStop {
                            return true
                        }

                        // Compute monotonic, glitch-free PTS; advance by frame interval on bad/jumpy PTS.
                        let rawPtsSec: Double? = (frame.pts >= 0) ? max(0.0, Double(frame.pts) * tbSec - streamStartSec) : nil
                        let ptsSec: Double
                        if let prev = lastPtsSec {
                            if let raw = rawPtsSec, raw > prev && (raw - prev) <= 1.0 {
                                ptsSec = raw
                            } else {
                                ptsSec = prev + clampedFrameInterval
                            }
                        } else {
                            ptsSec = rawPtsSec ?? 0.0
                        }
                        lastPtsSec = ptsSec

                        if firstPtsSec == nil {
                            firstPtsSec = ptsSec
                            wallOrigin = CACurrentMediaTime()
                        }
                        let originPts = firstPtsSec ?? ptsSec

                        // Use audio clock only when AVPlayer is actively playing; otherwise wall clock.
                        let wait: Double
                        if clockSnap.playing && clockSnap.seconds.isFinite && clockSnap.seconds > 0.05 {
                            wait = ptsSec - clockSnap.seconds
                        } else {
                            let elapsed = CACurrentMediaTime() - wallOrigin
                            wait = (ptsSec - originPts) - elapsed
                        }

                        if wait > 0.5 {
                            firstPtsSec = ptsSec
                            wallOrigin = CACurrentMediaTime()
                            if !interruptibleSleep(seconds: clampedFrameInterval, owner: alive) {
                                return false
                            }
                        } else if wait > 0.003 {
                            if !interruptibleSleep(seconds: wait, owner: alive) {
                                return false
                            }
                        }

                        if let cg = VesperFFMpegHelper.makeCGImage(from: frame, maxDimension: 960.0, rotationAngle: metrics.rotationAngle) {
                            let uiImage = UIImage(cgImage: cg)
                            alive.stateLock.lock()
                            alive.currentPosition = ptsSec
                            alive.stateLock.unlock()

                            // 1-frame-in-flight backpressure prevents RGBA backlog OOM on A13.
                            if alive.frameInFlight.wait(timeout: .now() + 0.25) == .success {
                                let sem = alive.frameInFlight
                                DispatchQueue.main.async { [weak self] in
                                    defer { sem.signal() }
                                    guard let s = self else { return }
                                    if let ap = s.audioPlayer {
                                        let playing = (ap.timeControlStatus == .playing && ap.rate > 0.0)
                                        let secs = ap.currentTime().seconds
                                        s.stateLock.lock()
                                        s.audioClockSnapshot = (playing, secs.isFinite ? secs : 0.0)
                                        s.stateLock.unlock()
                                    }
                                    s.imageView.image = uiImage
                                    if !scrubbing {
                                        s.slider.value = Float(min(s.totalDuration > 0.0 ? s.totalDuration : Double(s.slider.maximumValue), max(0.0, ptsSec)))
                                        s.timeLabel.text = Self.formatTime(ptsSec, total: s.totalDuration)
                                    }
                                }
                            }
                        }
                        return false
                    }
                    if shouldExit {
                        return
                    }
                }
            }
        }
    }

    private static func formatTime(_ current: Double, total: Double) -> String {
        func fmt(_ sec: Double) -> String {
            let s = max(0, Int(sec.isFinite ? sec : 0.0))
            return String(format: "%d:%02d", s / 60, s % 60)
        }
        return total > 0.0 ? "\(fmt(current)) / \(fmt(total))" : fmt(current)
    }
}

private enum VesperCachedMediaKind: Sendable {
    case photo
    case video
}

private struct VesperCachedMediaItem: Sendable {
    let url: URL
    let kind: VesperCachedMediaKind
    let format: String
    let fileExtension: String
    let width: Int
    let height: Int
    let durationMs: Int
    let fileSize: Int64
    let modifiedDate: Date
    let requiresSoftwareDecoder: Bool
    let hasAudioTrack: Bool
    let codecBadge: String?
}

private final class VesperMediaGridCell: UICollectionViewCell {
    static let reuseId = "VesperMediaGridCell"

    let imageView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        return iv
    }()

    private let badgeContainer: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        v.layer.cornerRadius = 5.0
        v.clipsToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let badgeLabel: UILabel = {
        let lbl = UILabel()
        lbl.font = UIFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold)
        lbl.textColor = .white
        lbl.translatesAutoresizingMaskIntoConstraints = false
        return lbl
    }()

    var representedPath: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.contentView.backgroundColor = UIColor(white: 0.14, alpha: 1.0)
        self.contentView.addSubview(self.imageView)
        self.contentView.addSubview(self.badgeContainer)
        self.badgeContainer.addSubview(self.badgeLabel)

        NSLayoutConstraint.activate([
            self.imageView.topAnchor.constraint(equalTo: self.contentView.topAnchor),
            self.imageView.leadingAnchor.constraint(equalTo: self.contentView.leadingAnchor),
            self.imageView.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor),
            self.imageView.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor),

            self.badgeContainer.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor, constant: -4.0),
            self.badgeContainer.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -4.0),

            self.badgeLabel.topAnchor.constraint(equalTo: self.badgeContainer.topAnchor, constant: 2.0),
            self.badgeLabel.bottomAnchor.constraint(equalTo: self.badgeContainer.bottomAnchor, constant: -2.0),
            self.badgeLabel.leadingAnchor.constraint(equalTo: self.badgeContainer.leadingAnchor, constant: 4.0),
            self.badgeLabel.trailingAnchor.constraint(equalTo: self.badgeContainer.trailingAnchor, constant: -4.0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        self.representedPath = nil
        self.imageView.image = nil
        self.badgeLabel.text = nil
        self.badgeContainer.isHidden = true
    }

    func configureBadge(text: String?) {
        if let text = text, !text.isEmpty {
            self.badgeLabel.text = text
            self.badgeContainer.isHidden = false
        } else {
            self.badgeLabel.text = nil
            self.badgeContainer.isHidden = true
        }
    }
}

private final class VesperPhotoPreviewViewController: UIViewController, UIScrollViewDelegate {
    private let item: VesperCachedMediaItem
    private let shareURL: URL
    private let onDelete: (() -> Void)?

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let infoLabel = UILabel()

    init(item: VesperCachedMediaItem, shareURL: URL, onDelete: (() -> Void)?) {
        self.item = item
        self.shareURL = shareURL
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .black

        let isRu = VesperRustBridge.prefersRussian
        self.title = self.item.format.uppercased()
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: isRu ? "Закрыть" : "Close",
            style: .plain,
            target: self,
            action: #selector(self.closeTapped)
        )
        let shareBtn = UIBarButtonItem(
            barButtonSystemItem: .action,
            target: self,
            action: #selector(self.shareTapped)
        )
        let deleteBtn = UIBarButtonItem(
            barButtonSystemItem: .trash,
            target: self,
            action: #selector(self.deleteTapped)
        )
        self.navigationItem.rightBarButtonItems = [shareBtn, deleteBtn]

        self.scrollView.delegate = self
        self.scrollView.minimumZoomScale = 1.0
        self.scrollView.maximumZoomScale = 4.0
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.scrollView)

        self.imageView.contentMode = .scaleAspectFit
        self.imageView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.addSubview(self.imageView)

        let sizeStr = ByteCountFormatter.string(fromByteCount: self.item.fileSize, countStyle: .file)
        let dims = (self.item.width > 0 && self.item.height > 0) ? "\(self.item.width)×\(self.item.height) • " : ""
        self.infoLabel.text = "\(self.item.format.uppercased()) • \(dims)\(sizeStr)"
        self.infoLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
        self.infoLabel.textColor = UIColor(white: 0.85, alpha: 1.0)
        self.infoLabel.textAlignment = .center
        self.infoLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        self.infoLabel.layer.cornerRadius = 8.0
        self.infoLabel.clipsToBounds = true
        self.infoLabel.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.infoLabel)

        NSLayoutConstraint.activate([
            self.scrollView.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            self.scrollView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.scrollView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.scrollView.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),

            self.imageView.widthAnchor.constraint(equalTo: self.scrollView.widthAnchor),
            self.imageView.heightAnchor.constraint(equalTo: self.scrollView.heightAnchor),
            self.imageView.centerXAnchor.constraint(equalTo: self.scrollView.centerXAnchor),
            self.imageView.centerYAnchor.constraint(equalTo: self.scrollView.centerYAnchor),

            self.infoLabel.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            self.infoLabel.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor, constant: -14.0),
            self.infoLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 180.0),
            self.infoLabel.heightAnchor.constraint(equalToConstant: 28.0),
        ])

        if let data = try? Data(contentsOf: self.item.url), let img = UIImage(data: data) {
            self.imageView.image = img
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return self.imageView
    }

    @objc private func closeTapped() {
        self.dismiss(animated: true)
    }

    @objc private func shareTapped() {
        let activity = UIActivityViewController(activityItems: [self.shareURL], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = self.view
            pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
        }
        self.present(activity, animated: true)
    }

    @objc private func deleteTapped() {
        let isRu = VesperRustBridge.prefersRussian
        let alert = UIAlertController(
            title: isRu ? "Удалить из кеша?" : "Delete from Cache?",
            message: isRu ? "Файл будет удалён только из локального кеша на iPhone." : "Removes this cached file locally on iPhone.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: isRu ? "Отмена" : "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: isRu ? "Удалить" : "Delete", style: .destructive, handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            let fm = FileManager.default
            try? fm.removeItem(at: strongSelf.item.url)
            let partialURL = URL(fileURLWithPath: strongSelf.item.url.path + "_partial")
            if fm.fileExists(atPath: partialURL.path) {
                try? fm.removeItem(at: partialURL)
            }
            strongSelf.onDelete?()
            strongSelf.dismiss(animated: true)
        }))
        self.present(alert, animated: true)
    }
}

private final class VesperThumbCacheBox: @unchecked Sendable {
    private let cache: NSCache<NSString, UIImage>

    init() {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 32 * 1024 * 1024
        self.cache = c
    }

    func object(forKey key: String) -> UIImage? {
        return self.cache.object(forKey: key as NSString)
    }

    func setObject(_ image: UIImage, forKey key: String, cost: Int) {
        self.cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeAllObjects() {
        self.cache.removeAllObjects()
    }
}

public final class VesperMediaCacheScreen: ViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let headerContainer = UIView()
    private let filterControl: UISegmentedControl
    private let statsLabel = UILabel()
    private let collectionView: UICollectionView
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private var allItems: [VesperCachedMediaItem] = []
    private var filteredItems: [VesperCachedMediaItem] = []
    private var isScanning: Bool = false

    private let thumbCache = VesperThumbCacheBox()
    private let thumbOpQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "org.vesper.mediacache.thumbs"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()
    private let tempLinkDir: URL
    private let cloneLock = NSLock()
    private var memoryWarningObserver: NSObjectProtocol?

    private var isRu: Bool {
        return VesperRustBridge.prefersRussian
    }

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let ru = VesperRustBridge.prefersRussian
        self.filterControl = UISegmentedControl(items: [
            ru ? "Все" : "All",
            ru ? "Фото" : "Photos",
            ru ? "Видео" : "Videos",
        ])
        self.filterControl.selectedSegmentIndex = 0

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2.0
        layout.minimumLineSpacing = 2.0
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        self.tempLinkDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vesper-media-links-\(UUID().uuidString)", isDirectory: true)

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = ru ? "Кеш фото и видео" : "Cached Media"
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .refresh,
            target: self,
            action: #selector(self.reloadCacheTapped)
        )

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] updated in
            guard let strongSelf = self else { return }
            let prevTheme = strongSelf.presentationData.theme
            strongSelf.presentationData = updated
            if prevTheme !== updated.theme {
                strongSelf.applyTheme()
            }
        })

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.thumbOpQueue.cancelAllOperations()
            self?.thumbCache.removeAllObjects()
        }
    }

    @available(*, unavailable)
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.thumbOpQueue.cancelAllOperations()
        self.presentationDataDisposable?.dispose()
        if let obs = self.memoryWarningObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        try? FileManager.default.removeItem(at: self.tempLinkDir)
    }

    override public func loadDisplayNode() {
        let node = ViewControllerTracingNode()
        self.displayNode = node

        self.filterControl.addTarget(self, action: #selector(self.filterChanged), for: .valueChanged)
        self.statsLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .regular)
        self.statsLabel.textAlignment = .center
        self.statsLabel.numberOfLines = 1

        self.headerContainer.addSubview(self.filterControl)
        self.headerContainer.addSubview(self.statsLabel)
        node.view.addSubview(self.headerContainer)

        self.collectionView.dataSource = self
        self.collectionView.delegate = self
        self.collectionView.alwaysBounceVertical = true
        self.collectionView.contentInsetAdjustmentBehavior = .never
        self.collectionView.register(VesperMediaGridCell.self, forCellWithReuseIdentifier: VesperMediaGridCell.reuseId)
        node.view.addSubview(self.collectionView)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.handleLongPress(_:)))
        self.collectionView.addGestureRecognizer(longPress)

        self.emptyLabel.font = UIFont.systemFont(ofSize: 15.0)
        self.emptyLabel.textAlignment = .center
        self.emptyLabel.numberOfLines = 0
        self.emptyLabel.isHidden = true
        node.view.addSubview(self.emptyLabel)

        self.spinner.hidesWhenStopped = true
        node.view.addSubview(self.spinner)

        self.applyTheme()
        self.displayNodeDidLoad()
        self.scanMediaCache()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let navLayout = self.navigationLayout(layout: layout)
        let topY = navLayout.navigationFrame.maxY
        let headerHeight: CGFloat = 70.0

        self.headerContainer.frame = CGRect(x: 0.0, y: topY, width: layout.size.width, height: headerHeight)
        self.filterControl.frame = CGRect(x: 16.0, y: 8.0, width: max(0.0, layout.size.width - 32.0), height: 32.0)
        self.statsLabel.frame = CGRect(x: 16.0, y: 46.0, width: max(0.0, layout.size.width - 32.0), height: 18.0)

        let gridTop = topY + headerHeight
        self.collectionView.frame = CGRect(x: 0.0, y: gridTop, width: layout.size.width, height: max(0.0, layout.size.height - gridTop))
        let bottomInset = layout.intrinsicInsets.bottom
        self.collectionView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0)
        self.collectionView.verticalScrollIndicatorInsets = self.collectionView.contentInset
        self.collectionView.collectionViewLayout.invalidateLayout()

        self.emptyLabel.frame = CGRect(x: 24.0, y: gridTop + 40.0, width: max(0.0, layout.size.width - 48.0), height: 100.0)
        self.spinner.center = CGPoint(x: layout.size.width * 0.5, y: gridTop + 80.0)
    }

    private func applyTheme() {
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(
            NavigationBarPresentationData(presentationData: self.presentationData),
            transition: .immediate
        )
        self.displayNode.backgroundColor = theme.list.plainBackgroundColor
        self.headerContainer.backgroundColor = theme.list.plainBackgroundColor
        self.collectionView.backgroundColor = theme.list.plainBackgroundColor
        self.statsLabel.textColor = theme.list.itemSecondaryTextColor
        self.emptyLabel.textColor = theme.list.itemSecondaryTextColor
        self.spinner.color = theme.list.itemSecondaryTextColor
    }

    @objc private func reloadCacheTapped() {
        self.thumbCache.removeAllObjects()
        self.scanMediaCache()
    }

    @objc private func filterChanged() {
        self.applyFilter()
    }

    private func applyFilter() {
        switch self.filterControl.selectedSegmentIndex {
        case 1:
            self.filteredItems = self.allItems.filter { $0.kind == .photo }
        case 2:
            self.filteredItems = self.allItems.filter { $0.kind == .video }
        default:
            self.filteredItems = self.allItems
        }

        let photosCount = self.allItems.filter { $0.kind == .photo }.count
        let videosCount = self.allItems.filter { $0.kind == .video }.count
        let totalBytes = self.allItems.reduce(Int64(0)) { $0 + $1.fileSize }
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        self.statsLabel.text = self.isRu
            ? "Фото: \(photosCount) • Видео: \(videosCount) • \(sizeStr) • RustCore"
            : "Photos: \(photosCount) • Videos: \(videosCount) • \(sizeStr) • RustCore"

        self.emptyLabel.isHidden = !self.filteredItems.isEmpty || self.isScanning
        if self.filteredItems.isEmpty && !self.isScanning {
            self.emptyLabel.text = self.isRu
                ? "В локальном кеше пока нет фото или видео.\nОткройте медиа в чатах и нажмите обновить."
                : "No cached photos or videos yet.\nOpen media in chats and refresh."
        }
        self.collectionView.reloadData()
    }

    // MARK: - RustCore Media Cache Scanner

    private func scanMediaCache() {
        guard !self.isScanning else { return }
        self.thumbOpQueue.cancelAllOperations()
        self.isScanning = true
        self.emptyLabel.isHidden = true
        self.statsLabel.text = self.isRu ? "Сканирование кеша через RustCore..." : "Scanning cache via RustCore..."
        self.spinner.startAnimating()

        let bundleId = Bundle.main.bundleIdentifier ?? "org.vesper.messenger.tg"
        let appGroupId = "group.\(bundleId)"
        let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = Self.scanDirectories(appGroupURL: containerURL)
            DispatchQueue.main.async {
                guard let strongSelf = self else { return }
                strongSelf.isScanning = false
                strongSelf.spinner.stopAnimating()
                strongSelf.allItems = scanned
                strongSelf.applyFilter()
            }
        }
    }

    private static func scanDirectories(appGroupURL: URL?) -> [VesperCachedMediaItem] {
        guard let root = appGroupURL else { return [] }
        let fm = FileManager.default
        let telegramData = root.appendingPathComponent("telegram-data", isDirectory: true)
        guard let accountEntries = try? fm.contentsOfDirectory(at: telegramData, includingPropertiesForKeys: nil) else {
            return []
        }

        var searchDirs: [URL] = []
        for entry in accountEntries where entry.lastPathComponent.hasPrefix("account-") {
            let mediaBase = entry.appendingPathComponent("postbox/media", isDirectory: true)
            searchDirs.append(mediaBase)
            searchDirs.append(mediaBase.appendingPathComponent("cache", isDirectory: true))
            searchDirs.append(mediaBase.appendingPathComponent("short-cache", isDirectory: true))
        }

        // Deduplicate Postbox hardlinked pairs (`file` vs `file_partial`) by fileResourceIdentifierKey.
        var candidatesByInode: [String: (url: URL, size: Int64, date: Date)] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]

        for dir in searchDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
                continue
            }
            for fileURL in files {
                let name = fileURL.lastPathComponent
                if name.hasSuffix(".meta") || name.hasPrefix("empty-") {
                    continue
                }
                guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let rawSize = values.fileSize,
                      rawSize >= 2048 else {
                    continue
                }
                let size64 = Int64(rawSize)
                let modDate = values.contentModificationDate ?? Date.distantPast
                let inodeKey: String
                if let fid = values.fileResourceIdentifier {
                    inodeKey = "\(fid)"
                } else {
                    inodeKey = fileURL.path
                }
                if let existing = candidatesByInode[inodeKey] {
                    // Prefer the non-_partial name over _partial hardlink.
                    if existing.url.lastPathComponent.hasSuffix("_partial") && !name.hasSuffix("_partial") {
                        candidatesByInode[inodeKey] = (fileURL, size64, modDate)
                    }
                } else {
                    candidatesByInode[inodeKey] = (fileURL, size64, modDate)
                }
            }
        }

        var items: [VesperCachedMediaItem] = []
        items.reserveCapacity(candidatesByInode.count)

        for entry in candidatesByInode.values {
            guard let header = Self.readPrefix(url: entry.url, maxBytes: 65536),
                  let json = VesperRustBridge.inspectMediaJSON(data: header),
                  let jsonData = json.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
                  let kindStr = dict["kind"] as? String else {
                continue
            }

            let mediaKind: VesperCachedMediaKind
            let ext: String
            switch kindStr {
            case "jpeg":
                mediaKind = .photo
                ext = "jpg"
            case "png":
                mediaKind = .photo
                ext = "png"
            case "webp":
                mediaKind = .photo
                ext = "webp"
            case "gif":
                mediaKind = .photo
                ext = "gif"
            case "mp4_mov":
                // Standalone `*_partial` files without a `moov` atom are incomplete
                // streaming chunks that AVFoundation cannot decode; filter them out.
                if entry.url.lastPathComponent.hasSuffix("_partial") && !Self.hasMP4MoovAtom(prefix: header, url: entry.url, fileSize: entry.size) {
                    continue
                }
                mediaKind = .video
                ext = "mp4"
            default:
                continue
            }

            let width = (dict["width"] as? NSNumber)?.intValue ?? 0
            let height = (dict["height"] as? NSNumber)?.intValue ?? 0
            let durationMs = (dict["duration_ms"] as? NSNumber)?.intValue ?? 0
            var finalWidth = width
            var finalHeight = height
            var finalDurationMs = durationMs
            var requiresSW = false
            var hasAudio = true
            var codecBadge: String? = nil

            if mediaKind == .video {
                let probe = VesperFFMpegHelper.probe(path: entry.url.path)
                if !probe.hasVideoStream {
                    // Audio-only MP4/M4A (voice notes/music/DASH audio) — exclude from Videos
                    // so tapping never presents QuickTime's audio-only `(( Q ))` screen.
                    continue
                }
                requiresSW = probe.requiresSoftwareDecoder
                hasAudio = probe.hasAudioStream
                codecBadge = VesperFFMpegHelper.codecBadge(for: probe.codecId)
                if finalWidth == 0 && probe.width > 0 { finalWidth = probe.width }
                if finalHeight == 0 && probe.height > 0 { finalHeight = probe.height }
                if finalDurationMs == 0 && probe.durationSeconds > 0.0 {
                    finalDurationMs = Int(probe.durationSeconds * 1000.0)
                }
            }

            items.append(VesperCachedMediaItem(
                url: entry.url,
                kind: mediaKind,
                format: kindStr == "mp4_mov" ? "mp4" : kindStr,
                fileExtension: ext,
                width: finalWidth,
                height: finalHeight,
                durationMs: finalDurationMs,
                fileSize: entry.size,
                modifiedDate: entry.date,
                requiresSoftwareDecoder: requiresSW,
                hasAudioTrack: hasAudio,
                codecBadge: codecBadge
            ))
        }

        items.sort { $0.modifiedDate > $1.modifiedDate }
        return items
    }

    private static func readPrefix(url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    private static func hasMP4MoovAtom(prefix: Data, url: URL, fileSize: Int64) -> Bool {
        let moov = Data([0x6D, 0x6F, 0x6F, 0x76]) // "moov"
        if prefix.range(of: moov) != nil {
            return true
        }
        guard fileSize > Int64(prefix.count),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        let tailLen: Int64 = min(131072, fileSize)
        let offset = UInt64(max(0, fileSize - tailLen))
        do {
            try handle.seek(toOffset: offset)
            if let tail = try handle.read(upToCount: Int(tailLen)) {
                return tail.range(of: moov) != nil
            }
        } catch {
            return false
        }
        return false
    }

    /// Creates a sandbox-readable local copy with the real file extension inside `tempLinkDir`.
    /// On iOS APFS, `copyItem` uses kernel copy-on-write `clonefile()` (near-zero I/O & disk space),
    /// whereas symlinks into the App Group container are rejected by `mediaserverd` for AVPlayer.
    private static func cloneWithExtension(item: VesperCachedMediaItem, tempDir: URL, lock: NSLock) -> URL {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let safeName = item.url.lastPathComponent
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        let dest = tempDir.appendingPathComponent("\(safeName).\(item.fileExtension)")
        if fm.fileExists(atPath: dest.path) {
            return dest
        }
        do {
            try fm.copyItem(at: item.url, to: dest)
            return dest
        } catch {
            // Fallback to hardlink, then symlink if APFS clone fails.
            if (try? fm.linkItem(at: item.url, to: dest)) != nil {
                return dest
            }
            try? fm.createSymbolicLink(at: dest, withDestinationURL: item.url)
            return dest
        }
    }

    private func clonedURL(for item: VesperCachedMediaItem) -> URL {
        return Self.cloneWithExtension(item: item, tempDir: self.tempLinkDir, lock: self.cloneLock)
    }

    private func loadThumbnail(for item: VesperCachedMediaItem, targetPx: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let key = item.url.path
        if let cached = self.thumbCache.object(forKey: key) {
            completion(cached)
            return
        }
        let cacheRef = self.thumbCache
        let tempDir = self.tempLinkDir
        let lockRef = self.cloneLock
        if item.kind == .photo {
            self.thumbOpQueue.addOperation {
                autoreleasepool {
                    let image = Self.decodePhotoThumbnail(url: item.url, maxPixelSize: targetPx)
                    if let img = image {
                        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4.0)
                        cacheRef.setObject(img, forKey: key, cost: cost)
                    }
                    DispatchQueue.main.async {
                        completion(image)
                    }
                }
            }
        } else {
            self.thumbOpQueue.addOperation {
                autoreleasepool {
                    let playableURL = Self.cloneWithExtension(item: item, tempDir: tempDir, lock: lockRef)
                    if item.requiresSoftwareDecoder {
                        let image = VesperFFMpegHelper.decodeFirstFrame(path: playableURL.path, maxDimension: targetPx)
                        if let img = image {
                            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4.0)
                            cacheRef.setObject(img, forKey: key, cost: cost)
                        }
                        DispatchQueue.main.async {
                            completion(image)
                        }
                        return
                    }
                    let asset = AVURLAsset(url: playableURL)
                    let gen = AVAssetImageGenerator(asset: asset)
                    gen.appliesPreferredTrackTransform = true
                    gen.maximumSize = CGSize(width: targetPx, height: targetPx)
                    let requested = CMTime.zero
                    gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: requested)]) { _, cgImg, _, _, _ in
                        let image: UIImage?
                        if let cg = cgImg {
                            image = UIImage(cgImage: cg)
                        } else {
                            image = VesperFFMpegHelper.decodeFirstFrame(path: playableURL.path, maxDimension: targetPx)
                        }
                        if let img = image {
                            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4.0)
                            cacheRef.setObject(img, forKey: key, cost: cost)
                        }
                        DispatchQueue.main.async {
                            completion(image)
                        }
                    }
                }
            }
        }
    }

    private static func decodePhotoThumbnail(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImg)
    }

    private static func formatDuration(ms: Int) -> String {
        let totalSec = max(0, ms / 1000)
        let m = totalSec / 60
        let s = totalSec % 60
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Actions

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let pt = gesture.location(in: self.collectionView)
        guard let idx = self.collectionView.indexPathForItem(at: pt),
              idx.item < self.filteredItems.count else {
            return
        }
        let item = self.filteredItems[idx.item]
        let sizeStr = ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
        let sheet = UIAlertController(
            title: "\(item.format.uppercased()) • \(sizeStr)",
            message: nil,
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: self.isRu ? "Поделиться / Сохранить" : "Share / Save", style: .default) { [weak self] _ in
            guard let strongSelf = self else { return }
            let shareURL = strongSelf.clonedURL(for: item)
            let activity = UIActivityViewController(activityItems: [shareURL], applicationActivities: nil)
            if let pop = activity.popoverPresentationController {
                pop.sourceView = strongSelf.collectionView
                pop.sourceRect = CGRect(origin: pt, size: CGSize(width: 1.0, height: 1.0))
            }
            strongSelf.present(activity, animated: true)
        })
        sheet.addAction(UIAlertAction(title: self.isRu ? "Удалить из кеша" : "Delete from Cache", style: .destructive) { [weak self] _ in
            guard let strongSelf = self else { return }
            let fm = FileManager.default
            try? fm.removeItem(at: item.url)
            let partialURL = URL(fileURLWithPath: item.url.path + "_partial")
            if fm.fileExists(atPath: partialURL.path) {
                try? fm.removeItem(at: partialURL)
            }
            strongSelf.scanMediaCache()
        })
        sheet.addAction(UIAlertAction(title: self.isRu ? "Отмена" : "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = self.collectionView
            pop.sourceRect = CGRect(origin: pt, size: CGSize(width: 1.0, height: 1.0))
        }
        self.present(sheet, animated: true)
    }

    // MARK: - UICollectionViewDataSource & Delegate

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return self.filteredItems.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: VesperMediaGridCell.reuseId, for: indexPath) as? VesperMediaGridCell else {
            return UICollectionViewCell()
        }
        let item = self.filteredItems[indexPath.item]
        let path = item.url.path
        cell.representedPath = path

        if item.kind == .video {
            let prefix = item.codecBadge.map { "▶ \($0) " } ?? "▶ "
            let dur = item.durationMs > 0 ? "\(prefix)\(Self.formatDuration(ms: item.durationMs))" : "\(prefix)MP4"
            cell.configureBadge(text: dur)
        } else if item.format == "gif" {
            cell.configureBadge(text: "GIF")
        } else {
            cell.configureBadge(text: nil)
        }

        let displayScale = collectionView.traitCollection.displayScale > 0.0 ? collectionView.traitCollection.displayScale : 3.0
        let targetPx = max(180.0, (collectionView.bounds.width / 3.0) * displayScale)
        self.loadThumbnail(for: item, targetPx: targetPx) { image in
            if cell.representedPath == path {
                cell.imageView.image = image
            }
        }
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let totalSpacing: CGFloat = 4.0
        let side = floor((collectionView.bounds.width - totalSpacing) / 3.0)
        return CGSize(width: max(44.0, side), height: max(44.0, side))
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < self.filteredItems.count else { return }
        let item = self.filteredItems[indexPath.item]
        let playableURL = self.clonedURL(for: item)

        if item.kind == .video {
            let canHWPlay = !item.requiresSoftwareDecoder && item.codecBadge == nil
            if canHWPlay {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
                try? AVAudioSession.sharedInstance().setActive(true)
                let player = AVPlayer(url: playableURL)
                let playerVC = AVPlayerViewController()
                playerVC.player = player
                self.present(playerVC, animated: true) {
                    player.play()
                }
            } else {
                let badge = item.codecBadge ?? "SW"
                let ffVC = VesperFFMpegPlayerViewController(
                    fileURL: playableURL,
                    codecBadge: badge,
                    hasAudio: item.hasAudioTrack,
                    durationSeconds: Double(item.durationMs) / 1000.0
                )
                self.present(ffVC, animated: true)
            }
        } else {
            let preview = VesperPhotoPreviewViewController(item: item, shareURL: playableURL) { [weak self] in
                self?.scanMediaCache()
            }
            let nav = UINavigationController(rootViewController: preview)
            nav.modalPresentationStyle = .fullScreen
            self.present(nav, animated: true)
        }
    }
}
