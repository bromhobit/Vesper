// SPDX-License-Identifier: GPL-2.0-or-later
// VesperBackgroundKeepalive — Opt-in silent audio keepalive for Vesper.
//
// Keeps the MTProto socket alive in background on custom bundle IDs that lack
// Apple PushKit/APNs VoIP certificates, while mixing cleanly with other audio
// (Spotify/YouTube/podcasts) and yielding immediately during calls or interruptions.
// Disabled by default; persisted under `org.vesper.backgroundKeepalive.enabled`.

import Foundation
import UIKit
import AVFoundation
import UserNotifications

public final class VesperBackgroundKeepalive: @unchecked Sendable {
    public static let shared = VesperBackgroundKeepalive()
    public static let enabledDefaultsKey = "org.vesper.backgroundKeepalive.enabled"
    public static let callStateChangedNotification = NSNotification.Name("VesperCallStateChanged")
    public static let stateChangedNotification = NSNotification.Name("VesperBackgroundKeepaliveChanged")

    private let lock = NSLock()
    private var observersInstalled: Bool = false
    private var isInBackground: Bool = false
    private var isCallActive: Bool = false
    private var silentPlayer: AVAudioPlayer?
    private var observerTokens: [NSObjectProtocol] = []

    public var isEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledDefaultsKey)
            if newValue {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            }
            NotificationCenter.default.post(name: Self.stateChangedNotification, object: nil, userInfo: ["enabled": newValue])
            DispatchQueue.main.async { [weak self] in
                self?.updatePlaybackState()
            }
        }
    }

    private init() {}

    public func installLifecycleObservers() {
        self.lock.lock()
        if self.observersInstalled {
            self.lock.unlock()
            return
        }
        self.observersInstalled = true
        self.lock.unlock()

        let nc = NotificationCenter.default
        let willResign = nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.lock.lock()
            strongSelf.isInBackground = true
            strongSelf.lock.unlock()
            strongSelf.updatePlaybackState()
        }
        let enterBg = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.lock.lock()
            strongSelf.isInBackground = true
            strongSelf.lock.unlock()
            strongSelf.updatePlaybackState()
        }
        let didBecomeActive = nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.lock.lock()
            strongSelf.isInBackground = false
            strongSelf.lock.unlock()
            strongSelf.stopSilentAudio()
        }
        let enterFg = nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.lock.lock()
            strongSelf.isInBackground = false
            strongSelf.lock.unlock()
            strongSelf.stopSilentAudio()
        }
        let interruption = nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let strongSelf = self else { return }
            let rawType = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            if rawType == AVAudioSession.InterruptionType.began.rawValue {
                strongSelf.stopSilentAudio()
            } else if rawType == AVAudioSession.InterruptionType.ended.rawValue {
                strongSelf.stopSilentAudio()
                strongSelf.updatePlaybackState()
            }
        }
        let mediaReset = nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.stopSilentAudio()
            strongSelf.updatePlaybackState()
        }
        let callState = nc.addObserver(forName: Self.callStateChangedNotification, object: nil, queue: .main) { [weak self] note in
            guard let strongSelf = self else { return }
            let active = (note.userInfo?["active"] as? Bool) ?? false
            strongSelf.lock.lock()
            strongSelf.isCallActive = active
            strongSelf.lock.unlock()
            if active {
                strongSelf.stopSilentAudio()
            } else {
                strongSelf.updatePlaybackState()
            }
        }
        self.lock.lock()
        self.observerTokens = [willResign, enterBg, didBecomeActive, enterFg, interruption, mediaReset, callState]
        self.lock.unlock()
    }

    private func updatePlaybackState() {
        self.lock.lock()
        let shouldRun = UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey) &&
            self.isInBackground &&
            !self.isCallActive
        self.lock.unlock()

        if shouldRun {
            self.startSilentAudio()
        } else {
            self.stopSilentAudio()
        }
    }

    private func startSilentAudio() {
        self.lock.lock()
        if let existing = self.silentPlayer, existing.isPlaying {
            self.lock.unlock()
            return
        }
        self.lock.unlock()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let wavData = Self.makeSilentWAVData(sampleRate: 8000, durationSeconds: 1)
            let player = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            player.volume = 0.0
            player.numberOfLoops = -1
            player.prepareToPlay()
            if player.play() {
                self.lock.lock()
                self.silentPlayer = player
                self.lock.unlock()
            }
        } catch {
            self.stopSilentAudio()
        }
    }

    private func stopSilentAudio() {
        self.lock.lock()
        let player = self.silentPlayer
        self.silentPlayer = nil
        self.lock.unlock()
        player?.stop()
    }

    /// Generates a minimal 1-second 8 kHz 16-bit mono silent PCM WAV in memory.
    private static func makeSilentWAVData(sampleRate: UInt32, durationSeconds: UInt32) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let bytesPerSample = UInt32(channels * (bitsPerSample / 8))
        let byteRate = sampleRate * bytesPerSample
        let dataSize = sampleRate * durationSeconds * bytesPerSample
        let riffSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(Int(44 + dataSize))

        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendU16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendU32(riffSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendU32(16) // PCM chunk size
        appendU16(1)  // PCM format
        appendU16(channels)
        appendU32(sampleRate)
        appendU32(byteRate)
        appendU16(UInt16(bytesPerSample))
        appendU16(bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendU32(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
