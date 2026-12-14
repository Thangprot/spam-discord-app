import Foundation
import Darwin
import AVFoundation
import Accelerate
import SwiftUI
import UIKit

// ==============================================================================
// MARK: - AUDIO SOURCE, VOICE CHANGER, STEREO PANNING & TRUE DECIBEL (dB) HELPERS
// ==============================================================================

extension ModuleSealShards {
    static let dsp: [UInt8] = [0x7C, 0x41, 0xE9, 0x23, 0xB6, 0x58, 0x0F, 0xD4]
}

enum AudioDecibels {
    /// Chuyển đổi dB sang hệ số tuyến tính an toàn tuyệt đối với IEEE-754 Float32 (chặn tràn Inf/NaN khi kéo tới +1000 dB!)
    @inline(__always)
    static func dbToLinear(_ db: Float) -> Float {
        guard db.isFinite else { return 1.0 }
        let clamped = max(-60.0, min(80.0, db))
        return pow(10.0, clamped / 20.0)
    }

    @inline(__always)
    static func linearToDb(_ linear: Float) -> Float {
        guard linear.isFinite else { return -60.0 }
        return 20.0 * log10(max(1e-4, linear))
    }

    static func formatGainDb(_ db: Float) -> String {
        guard db.isFinite else { return "0 dB" }
        if abs(db) < 0.05 { return "0 dB" }
        let rounded = Int(db.rounded())
        return rounded >= 0 ? "+\(rounded) dB" : "\(rounded) dB"
    }

    static func formatGainDbWithPercent(_ db: Float) -> String {
        guard db.isFinite else { return "0 dB" }
        let safeDb = min(1000.0, max(-120.0, db))
        if abs(safeDb) < 0.05 { return "0 dB (100%)" }
        let rounded = Int(safeDb.rounded())
        let dbText = rounded >= 0 ? "+\(rounded) dB" : "\(rounded) dB"
        if safeDb <= 40.0 {
            let pct = Int((pow(10.0, Double(safeDb) / 20.0) * 100.0).rounded())
            if pct >= 10000 {
                return "\(dbText) (\(pct / 1000)k%)"
            }
            return "\(dbText) (\(pct)%)"
        } else if safeDb <= 80.0 {
            let mPct = Int((pow(10.0, Double(safeDb) / 20.0) / 10000.0).rounded())
            return "\(dbText) (\(mPct)M%)"
        } else if safeDb < 500.0 {
            return "\(dbText) (SIÊU CẤP)"
        } else if safeDb < 999.5 {
            return "\(dbText) (CỰC ĐẠI)"
        } else {
            return "+1000 dB (MAX ĐỈNH)"
        }
    }
}

enum AudioSourceMode: String, CaseIterable, Identifiable {
    case musicOnly = "Xả Nhạc"
    case liveMicOnly = "Nói Qua Mic"
    case musicAndMic = "Nhạc + Mic"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .musicOnly: return "music.note.list"
        case .liveMicOnly: return "mic.fill"
        case .musicAndMic: return "waveform.and.mic"
        }
    }

    var subtitle: String {
        switch self {
        case .musicOnly: return "Phát file nhạc / âm thanh trong danh sách"
        case .liveMicOnly: return "Thu giọng trực tiếp từ Mic iPhone phát qua dàn Token"
        case .musicAndMic: return "Vừa phát nhạc nền vừa nói qua Mic đè lên cùng lúc"
        }
    }

    var usesMicrophone: Bool {
        self == .liveMicOnly || self == .musicAndMic
    }
}

enum VoiceChangerPreset: String, CaseIterable, Identifiable {
    case normal = "Giọng Gốc"
    case deep = "Giọng Trầm"
    case superDeep = "Trầm Nặng (Boss)"
    case female = "Giọng Nữ / Cao"
    case chipmunk = "Chipmunk"
    case robot = "Robot Máy Móc"
    case demon = "Ác Quỷ (Demon)"
    case megaphone = "Loa Phóng Thanh"
    case echoKaraoke = "Vang Phòng Thu"
    case cavernRoar = "Vang Hút (Hang Động)"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .normal: return "person.wave.2.fill"
        case .deep: return "waveform.path.ecg"
        case .superDeep: return "speaker.zzz.fill"
        case .female: return "sparkles"
        case .chipmunk: return "hare.fill"
        case .robot: return "cpu.fill"
        case .demon: return "flame.fill"
        case .megaphone: return "megaphone.fill"
        case .echoKaraoke: return "music.mic"
        case .cavernRoar: return "tornado"
        }
    }

    var defaultPitchSemitones: Float {
        switch self {
        case .normal: return 0
        case .deep: return -4.5
        case .superDeep: return -7.5
        case .female: return 4.5
        case .chipmunk: return 8.0
        case .robot: return 0
        case .demon: return -5.5
        case .megaphone: return 0
        case .echoKaraoke: return 0
        case .cavernRoar: return 0
        }
    }
}

enum ReverbStyle: String, CaseIterable, Identifiable {
    case studioHall = "Vang Phòng Thu"
    case cavernRoar = "Vang Hút (Hang Động)"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .studioHall: return "music.mic"
        case .cavernRoar: return "tornado"
        }
    }
}

enum StereoEarMode: String, CaseIterable, Identifiable {
    case left = "Tai Trái"
    case center = "Ở Giữa"
    case right = "Tai Phải"
    case auto8D = "Đảo 8D"
    case custom = "Tùy Chỉnh"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .left: return "ear.badge.waveform"
        case .center: return "headphones"
        case .right: return "ear.fill"
        case .auto8D: return "infinity.circle.fill"
        case .custom: return "slider.horizontal.below.rectangle"
        }
    }
}

// ==============================================================================
// MARK: - LOW-LATENCY REALTIME MICROPHONE CAPTURE ENGINE (48kHz FLOAT32)
// ==============================================================================

final class LiveMicCaptureEngine: @unchecked Sendable {
    static let shared = LiveMicCaptureEngine()

    private let lock = NSLock()
    private let capacity = 48000 // 1.0s circular buffer @ 48kHz
    private var ringBuffer: [Float]
    private var writeIndex: Int = 0
    private var readIndex: Int = 0
    private var availableCount: Int = 0
    private var latestInputRMS: Float = 0

    private var audioEngine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var configObserver: NSObjectProtocol?
    private var restartWorkItem: DispatchWorkItem?
    private var activeHardwareSampleRate: Double = 48000.0
    private var _isCapturing: Bool = false
    private var _isActivating: Bool = false
    private var hasPrimedJitterBuffer: Bool = false

    // Scratch buffers dùng riêng trên audio render/tap thread (không cấp phát mỗi callback)
    private var monoScratch: [Float] = []
    private var resampleScratch: [Float] = []

    private init() {
        self.ringBuffer = [Float](repeating: 0, count: capacity)
    }

    var isCapturing: Bool {
        lock.lock()
        let v = _isCapturing
        lock.unlock()
        return v
    }

    var isActivatingNow: Bool {
        lock.lock()
        let v = _isActivating
        lock.unlock()
        return v
    }

    /// True ngay cả trong lúc đang chuyển AVAudioSession sang .playAndRecord — chống BackgroundManager ghi đè lại .playback!
    var isActivelyUsingMicrophone: Bool {
        lock.lock()
        let v = _isActivating || _isCapturing
        lock.unlock()
        return v
    }

    var currentInputLevel: Float {
        lock.lock()
        let v = latestInputRMS
        lock.unlock()
        return v
    }

    static func requestPermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { cont in
                session.requestRecordPermission { granted in
                    cont.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    private func teardownEngineOnly() {
        restartWorkItem?.cancel()
        restartWorkItem = nil
        if let obs = configObserver {
            NotificationCenter.default.removeObserver(obs)
            configObserver = nil
        }
        if let eng = audioEngine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
            eng.reset()
        }
        audioEngine = nil
        converter = nil
    }

    func startCapture(forceRestart: Bool = false) throws {
        let session = AVAudioSession.sharedInstance()
        if !forceRestart, isCapturing, let eng = audioEngine, eng.isRunning, session.category == .playAndRecord {
            return
        }

        // Bật cờ _isActivating TRƯỚC KHI đụng vào AVAudioSession để mọi observer (routeChange / BackgroundManager) không giật lại .playback!
        lock.lock()
        _isActivating = true
        _isCapturing = false
        lock.unlock()
        defer {
            lock.lock()
            _isActivating = false
            lock.unlock()
        }

        teardownEngineOnly()
        // Tạm tắt AVAudioEngine phụ của BackgroundManager để tránh xung đột phần cứng 2 engine đồng thời
        BackgroundManager.shared.pauseSecondaryEngineForMicrophone()

        // Dùng bộ options hợp lệ 100% cho .playAndRecord trên iOS (KHÔNG trộn .allowBluetoothA2DP/.allowAirPlay gây lỗi -50 hoặc khóa Mic Bluetooth)
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
        } catch {
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .mixWithOthers])
            } catch {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            }
        }
        try? session.setPreferredSampleRate(48000.0)
        try? session.setPreferredIOBufferDuration(0.01) // 10ms low latency
        try session.setActive(true, options: [])
        // Mở tối đa 100% công suất thu phần cứng Microphone của iPhone (tránh mức mặc định nhỏ của iOS)
        if session.isInputGainSettable {
            try? session.setInputGain(1.0)
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        var hwFormat = inputNode.outputFormat(forBus: 0)
        if hwFormat.sampleRate <= 0 || hwFormat.channelCount == 0 {
            hwFormat = inputNode.inputFormat(forBus: 0)
        }
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw NSError(domain: "LiveMic", code: -1, userInfo: [NSLocalizedDescriptionKey: "Không nhận diện được phần cứng Mic iPhone."])
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000.0,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "LiveMic", code: -2, userInfo: [NSLocalizedDescriptionKey: "Không tạo được định dạng 48kHz cho Mic."])
        }

        self.converter = AVAudioConverter(from: hwFormat, to: targetFormat)
        self.activeHardwareSampleRate = hwFormat.sampleRate

        lock.lock()
        writeIndex = 0
        readIndex = 0
        availableCount = 0
        hasPrimedJitterBuffer = false
        latestInputRMS = 0
        lock.unlock()

        inputNode.removeTap(onBus: 0)
        // format: nil -> CoreAudio tự bám đúng định dạng phần cứng (48kHz, 44.1kHz, 16kHz AirPods HFP...), không bao giờ crash/tịt khi đổi tai nghe!
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] pcmBuf, _ in
            guard let self = self else { return }
            self.ingestHardwareBuffer(pcmBuf, targetFormat: targetFormat)
        }

        // Lắng nghe AVAudioEngineConfigurationChange: nếu iOS tạm dừng engine khi đổi route/cuộc gọi, tự khởi động lại ngay!
        self.configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.handleAudioRouteOrConfigChange()
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine

        lock.lock()
        _isCapturing = true
        lock.unlock()
    }

    /// Tự động phục hồi bộ thu Mic khi đổi tai nghe Bluetooth / rút dây / kết thúc cuộc gọi / iOS reset AudioEngine
    func handleAudioRouteOrConfigChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard self.isCapturing, !self.isActivatingNow else { return }
            self.restartWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                guard self.isCapturing, !self.isActivatingNow else { return }
                let session = AVAudioSession.sharedInstance()
                let srChanged = session.sampleRate > 0 && abs(session.sampleRate - self.activeHardwareSampleRate) > 100.0
                if self.audioEngine?.isRunning != true || session.category != .playAndRecord || srChanged {
                    try? self.startCapture(forceRestart: true)
                }
            }
            self.restartWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
        }
    }

    /// Watchdog gọi định kỳ mỗi 5s để đảm bảo Mic không bao giờ bị iOS đóng ngầm
    func ensureRunningIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard self.isCapturing, !self.isActivatingNow else { return }
            let session = AVAudioSession.sharedInstance()
            if self.audioEngine?.isRunning != true || session.category != .playAndRecord {
                try? self.startCapture(forceRestart: true)
            }
        }
    }

    func stopCapture(restorePlaybackSession: Bool = true) {
        lock.lock()
        _isCapturing = false
        _isActivating = false
        writeIndex = 0
        readIndex = 0
        availableCount = 0
        hasPrimedJitterBuffer = false
        latestInputRMS = 0
        lock.unlock()

        if Thread.isMainThread {
            teardownEngineOnly()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.teardownEngineOnly()
            }
        }

        if restorePlaybackSession {
            BackgroundManager.shared.releaseMicrophoneAndSyncSession()
        }
    }

    private func ingestHardwareBuffer(_ pcmBuf: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        let inFrames = Int(pcmBuf.frameLength)
        let sr = pcmBuf.format.sampleRate
        let chCount = Int(pcmBuf.format.channelCount)
        guard inFrames > 0, sr > 0, chCount > 0 else { return }

        // 1. Đường siêu tốc Float32 chuẩn iOS (hỗ trợ 48kHz, 44.1kHz, 24kHz, 16kHz AirPods HFP, đơn/đa kênh, interleaved/non-interleaved)
        if pcmBuf.format.commonFormat == .pcmFormatFloat32 {
            if abs(sr - 48000.0) < 1.0, !pcmBuf.format.isInterleaved, chCount == 1, let ch = pcmBuf.floatChannelData {
                pushMonoSamples(UnsafeBufferPointer(start: ch[0], count: inFrames))
                return
            }

            if monoScratch.count < inFrames {
                monoScratch = [Float](repeating: 0, count: inFrames)
            }
            if !pcmBuf.format.isInterleaved, let ch = pcmBuf.floatChannelData {
                if chCount == 1 {
                    let src = ch[0]
                    for i in 0..<inFrames { monoScratch[i] = src[i] }
                } else {
                    let invCh = 1.0 / Float(chCount)
                    for i in 0..<inFrames {
                        var sum: Float = 0
                        for c in 0..<chCount { sum += ch[c][i] }
                        monoScratch[i] = sum * invCh
                    }
                }
            } else {
                let abl = UnsafeMutableAudioBufferListPointer(pcmBuf.mutableAudioBufferList)
                guard let mData = abl.first?.mData else { return }
                let src = mData.assumingMemoryBound(to: Float.self)
                let invCh = 1.0 / Float(chCount)
                for i in 0..<inFrames {
                    var sum: Float = 0
                    let base = i * chCount
                    for c in 0..<chCount { sum += src[base + c] }
                    monoScratch[i] = sum * invCh
                }
            }

            resampleAndPushMono(inFrames: inFrames, sourceSampleRate: sr)
            return
        }

        // 2. Đường dự phòng Int16 (một số tai nghe Bluetooth / Mic ngoài USB trả Int16)
        if pcmBuf.format.commonFormat == .pcmFormatInt16 {
            if monoScratch.count < inFrames {
                monoScratch = [Float](repeating: 0, count: inFrames)
            }
            let scale: Float = 1.0 / (32768.0 * Float(chCount))
            if !pcmBuf.format.isInterleaved, let ch = pcmBuf.int16ChannelData {
                for i in 0..<inFrames {
                    var sum: Float = 0
                    for c in 0..<chCount { sum += Float(ch[c][i]) }
                    monoScratch[i] = sum * scale
                }
            } else {
                let abl = UnsafeMutableAudioBufferListPointer(pcmBuf.mutableAudioBufferList)
                guard let mData = abl.first?.mData else { return }
                let src = mData.assumingMemoryBound(to: Int16.self)
                for i in 0..<inFrames {
                    var sum: Float = 0
                    let base = i * chCount
                    for c in 0..<chCount { sum += Float(src[base + c]) }
                    monoScratch[i] = sum * scale
                }
            }
            resampleAndPushMono(inFrames: inFrames, sourceSampleRate: sr)
            return
        }

        // 3. Fallback AVAudioConverter (cho định dạng hiếm như Int32)
        if self.converter == nil || self.converter?.inputFormat != pcmBuf.format {
            self.converter = AVAudioConverter(from: pcmBuf.format, to: targetFormat)
        }
        guard let conv = self.converter else { return }
        conv.reset()
        let ratio = 48000.0 / sr
        let outCap = AVAudioFrameCount(ceil(Double(inFrames) * ratio)) + 128
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else { return }

        var supplied = false
        var err: NSError?
        let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return pcmBuf
        }
        if status != .error, err == nil, outBuf.frameLength > 0, let outCh = outBuf.floatChannelData {
            pushMonoSamples(UnsafeBufferPointer(start: outCh[0], count: Int(outBuf.frameLength)))
        }
    }

    private func resampleAndPushMono(inFrames: Int, sourceSampleRate sr: Double) {
        if abs(sr - 48000.0) < 1.0 {
            monoScratch.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                pushMonoSamples(UnsafeBufferPointer(start: base, count: inFrames))
            }
            return
        }
        let outFrames = max(1, Int(round(Double(inFrames) * 48000.0 / sr)))
        if resampleScratch.count < outFrames {
            resampleScratch = [Float](repeating: 0, count: outFrames)
        }
        let step = sr / 48000.0
        let maxIdx = inFrames - 1
        var pos = 0.0
        for i in 0..<outFrames {
            let i0 = min(maxIdx, Int(pos))
            let i1 = min(maxIdx, i0 + 1)
            let frac = Float(pos - Double(i0))
            resampleScratch[i] = monoScratch[i0] * (1.0 - frac) + monoScratch[i1] * frac
            pos += step
        }
        resampleScratch.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            pushMonoSamples(UnsafeBufferPointer(start: base, count: outFrames))
        }
    }

    private func pushMonoSamples(_ samples: UnsafeBufferPointer<Float>) {
        let n = samples.count
        guard n > 0 else { return }

        var sumSq: Float = 0
        for i in 0..<n {
            let s = samples[i]
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(n))

        lock.lock()
        latestInputRMS = latestInputRMS * 0.65 + rms * 0.35

        // Giữ độ trễ cực thấp (~20-60ms): nếu buffer dồn quá 4800 mẫu (100ms), xả bớt phần cũ để giọng nói luôn tức thời!
        let maxAllowedLatencySamples = 4800
        if availableCount + n > maxAllowedLatencySamples {
            let drop = (availableCount + n) - 2880 // giữ đúng 60ms gần nhất
            if drop > 0 && drop <= availableCount {
                readIndex = (readIndex + drop) % capacity
                availableCount -= drop
            }
        }

        for i in 0..<n {
            ringBuffer[writeIndex] = samples[i]
            writeIndex = (writeIndex + 1) % capacity
        }
        availableCount = min(capacity, availableCount + n)
        if availableCount >= 1440 { // Đệm tối thiểu 30ms trước khi xuất để chống khựng
            hasPrimedJitterBuffer = true
        }
        lock.unlock()
    }

    /// Đọc đúng 960 mẫu (20ms @ 48kHz) vào mảng đích không cấp phát bộ nhớ mới
    func popFrame960(into out: inout [Float], noiseGateThreshold: Float) -> Bool {
        lock.lock()
        guard _isCapturing, hasPrimedJitterBuffer, availableCount >= 960 else {
            if availableCount == 0 {
                hasPrimedJitterBuffer = false
            }
            lock.unlock()
            for i in 0..<960 { out[i] = 0 }
            return false
        }

        var sumSq: Float = 0
        for i in 0..<960 {
            let v = ringBuffer[readIndex]
            readIndex = (readIndex + 1) % capacity
            out[i] = v
            sumSq += v * v
        }
        availableCount -= 960
        lock.unlock()

        let rms = sqrt(sumSq / 960.0)
        if noiseGateThreshold > 0 && rms < noiseGateThreshold {
            for i in 0..<960 { out[i] = 0 }
            return false
        }
        return true
    }
}

// ==============================================================================
// MARK: - STUDIO MULTIBAND VOICE & MUSIC MASTERING DSP (TO RÕ LỜI • 3000% KHÔNG BỊ RÈ)
// ==============================================================================

final class RealtimeAudioDSPProcessor {
    // Cấu hình DSP nhận trực tiếp từ Cloudflare Worker (RAM-only)
    private let sampleRate: Float
    private let lookaheadSamples: Int
    private let limiterCeiling: Float
    private let micHpCoeff: Float
    private let musicHpCoeff: Float
    private let lowXoAlpha: Float
    private let highXoAlpha: Float
    private let presenceXoAlpha: Float
    private let micSpeechNormBase: Float
    private let robotStep1: Float
    private let robotStep2: Float
    private let robotCombDelay: Int
    private let echoDelayL: Int
    private let echoDelayR: Int

    // Dual-tap Hann-windowed pitch shifter buffer (power-of-two mask 2047)
    private let pitchBufSize = 2048
    private let pitchMask = 2047
    private var pitchBufL: [Float]
    private var pitchBufR: [Float]
    private var pitchWriteIdx: Int = 0
    private var pitchPhase: Float = 0
    private var demonPhase: Float = 0

    // Robot RingMod + Metallic Comb Resonator
    private var ringPhase1: Float = 0
    private var ringPhase2: Float = 0
    private let combSize = 256
    private var combBufL: [Float]
    private var combBufR: [Float]
    private var combIdx: Int = 0

    // Stereo Ping-Pong Echo / Karaoke Delay (up to 400ms = 19,200 samples @ 48kHz)
    private let echoSize = 19200
    private var echoBufL: [Float]
    private var echoBufR: [Float]
    private var echoIdx: Int = 0
    private var echoDampL: Float = 0
    private var echoDampR: Float = 0

    // Studio Schroeder 4-Comb Stereo Hall Reverb + 2-Allpass Diffuser (Vang Đại Sảnh ấm, dày cho cả Giọng nói & Nhạc)
    private let hallCombLen0L = 1559, hallCombLen0R = 1597
    private let hallCombLen1L = 1823, hallCombLen1R = 1867
    private let hallCombLen2L = 2089, hallCombLen2R = 2137
    private let hallCombLen3L = 2381, hallCombLen3R = 2437
    private var hallC0L: [Float], hallC0R: [Float]
    private var hallC1L: [Float], hallC1R: [Float]
    private var hallC2L: [Float], hallC2R: [Float]
    private var hallC3L: [Float], hallC3R: [Float]
    private var hIdx0L = 0, hIdx0R = 0, hIdx1L = 0, hIdx1R = 0
    private var hIdx2L = 0, hIdx2R = 0, hIdx3L = 0, hIdx3R = 0
    private var hLp0L: Float = 0, hLp0R: Float = 0, hLp1L: Float = 0, hLp1R: Float = 0
    private var hLp2L: Float = 0, hLp2R: Float = 0, hLp3L: Float = 0, hLp3R: Float = 0

    private let hallApLen0 = 263, hallApLen1 = 593
    private var hallAp0L: [Float], hallAp0R: [Float]
    private var hallAp1L: [Float], hallAp1R: [Float]
    private var hApIdx0 = 0, hApIdx1 = 0

    // Vang Hút Hang Động (Cavern/Tunnel Roar Reverb + 185.75ms / 118.15ms / 371.52ms Dual Feedback Loop)
    private let cavCombLen0 = 279   // 5.81ms metallic tube resonator @ 48kHz
    private let cavCombLen1 = 843   // 17.56ms
    private let cavCombLen2 = 947   // 19.73ms
    private let cavCombLen3 = 1114  // 23.21ms
    private let cavCombLen4 = 1709  // 35.60ms
    private let cavCombLen5 = 2267  // 47.23ms
    private var cavC0: [Float], cavC1: [Float], cavC2: [Float], cavC3: [Float], cavC4: [Float], cavC5: [Float]
    private var cavCIdx0 = 0, cavCIdx1 = 0, cavCIdx2 = 0, cavCIdx3 = 0, cavCIdx4 = 0, cavCIdx5 = 0
    private var cavCLp0: Float = 0, cavCLp1: Float = 0, cavCLp2: Float = 0, cavCLp3: Float = 0, cavCLp4: Float = 0, cavCLp5: Float = 0
    private var cavCHp0: Float = 0, cavCHp1: Float = 0, cavCHp2: Float = 0, cavCHp3: Float = 0, cavCHp4: Float = 0, cavCHp5: Float = 0
    private var cavCHpP0: Float = 0, cavCHpP1: Float = 0, cavCHpP2: Float = 0, cavCHpP3: Float = 0, cavCHpP4: Float = 0, cavCHpP5: Float = 0

    private let cavApLen0 = 193, cavApLen1 = 419, cavApLen2 = 677
    private var cavAp0: [Float], cavAp1: [Float], cavAp2: [Float]
    private var cavApIdx0 = 0, cavApIdx1 = 0, cavApIdx2 = 0

    private let cavDelSize = 24000
    private let cavTap1Len = 8916   // 185.75ms primary repeat
    private let cavTap2Len = 5671   // 118.15ms cross-loop repeat
    private let cavTap3Len = 17833  // 371.52ms 2nd harmonic repeat
    private var cavDelBuf1: [Float], cavDelBuf2: [Float]
    private var cavDelWIdx = 0
    private var cavDLp1: Float = 0, cavDLp2: Float = 0
    private var cavDHp1: Float = 0, cavDHpP1: Float = 0
    private var cavDHp2: Float = 0, cavDHpP2: Float = 0
    private var cavOutHp: Float = 0, cavOutHpP: Float = 0
    private let cavHpLoopCoeff: Float
    private let cavLpCombAlpha: Float
    private let cavLpEchoAlpha: Float
    private let cavOutHpCoeff: Float
    // Wide zero-whistle 720 Hz (Q=0.65, +6.5 dB) Tunnel Warmth EQ strictly outside feedback loop
    private let cavEqB0: Float, cavEqB1: Float, cavEqB2: Float, cavEqA1: Float, cavEqA2: Float
    private var cavEqX1: Float = 0, cavEqX2: Float = 0, cavEqY1: Float = 0, cavEqY2: Float = 0

    // Live Mic Pre-Conditioner (2-pole 90Hz Plosive HPF + Smart Expander + Voice Chest Bass + Ear Presence + 5.8kHz De-Esser)
    private var micHp1State: Float = 0
    private var micHp1Prev: Float = 0
    private var micHp2State: Float = 0
    private var micHp2Prev: Float = 0
    private var micAgcGain: Float = 1.0
    private var micGateEnv: Float = 1.0
    private var micChestLpState: Float = 0
    private var micPresLpState: Float = 0
    private var deEssLpState: Float = 0
    private var deEssEnv: Float = 0

    // Sub-rumble & Clean-Mode Filter states
    private var subHpStateL: Float = 0
    private var subHpStateR: Float = 0
    private var subPrevInL: Float = 0
    private var subPrevInR: Float = 0
    private var cleanLpStateL: Float = 0
    private var cleanLpStateR: Float = 0

    // Phase-Coherent 3-Band Crossover + Vocal Presence Split states
    private var xoLowL: Float = 0
    private var xoLowR: Float = 0
    private var xoHighL: Float = 0
    private var xoHighR: Float = 0
    private var xoPresL: Float = 0
    private var xoPresR: Float = 0

    // Smooth Band Envelope Followers (ngăn Bass đè lời & chống méo sóng vuông gây rè!)
    private var lowBandEnv: Float = 0
    private var midBandEnv: Float = 0
    private var highBandEnv: Float = 0
    private var loudnessRmsEnv: Float = 0.08

    // 72-Sample (1.5ms @ 48kHz) True-Peak Lookahead Brickwall Envelope Limiter
    private let laRingSize = 256
    private let laRingMask = 255
    private var laBufL: [Float]
    private var laBufR: [Float]
    private var laWriteIdx: Int = 0
    private var limGain: Float = 1.0

    // 8D Auto-Pan LFO & Anti-click seek/mute envelope
    private var autoPanPhase: Float = 0
    private var fadeGain: Float = 1.0

    init(dspConfig: RemoteAudioDspDTO) {
        let fs = Float(max(24000, dspConfig.opus_sample_rate ?? 48000))
        self.sampleRate = fs
        self.lookaheadSamples = max(16, min(200, dspConfig.lookahead_samples ?? 72))
        self.limiterCeiling = max(0.75, min(0.985, dspConfig.limiter_ceiling ?? 0.965))

        let micFc = max(40.0, min(220.0, dspConfig.mic_hp_hz ?? 90.0))
        let musicFc = max(20.0, min(120.0, dspConfig.music_hp_hz ?? 42.0))
        let lowXoFc = max(80.0, min(320.0, dspConfig.low_xo_hz ?? 165.0))
        let highXoFc = max(2200.0, min(7500.0, dspConfig.high_xo_hz ?? 4200.0))

        self.micHpCoeff = exp(-2.0 * Float.pi * micFc / fs)
        self.musicHpCoeff = exp(-2.0 * Float.pi * musicFc / fs)
        self.lowXoAlpha = 1.0 - exp(-2.0 * Float.pi * lowXoFc / fs)
        self.highXoAlpha = 1.0 - exp(-2.0 * Float.pi * highXoFc / fs)
        self.presenceXoAlpha = 1.0 - exp(-2.0 * Float.pi * 1300.0 / fs)
        self.micSpeechNormBase = AudioDecibels.dbToLinear(max(6.0, min(26.0, dspConfig.mic_speech_norm_db ?? 16.0)))

        let rHz1 = dspConfig.robot_mod_hz1 ?? 58.0
        let rHz2 = dspConfig.robot_mod_hz2 ?? 116.0
        self.robotStep1 = 2.0 * Float.pi * rHz1 / fs
        self.robotStep2 = 2.0 * Float.pi * rHz2 / fs
        self.robotCombDelay = max(32, min(240, dspConfig.robot_comb_samples ?? 178))
        self.echoDelayL = max(1200, min(18000, dspConfig.echo_delay_l ?? 8640))
        self.echoDelayR = max(1200, min(18800, dspConfig.echo_delay_r ?? 12960))

        self.pitchBufL = [Float](repeating: 0, count: pitchBufSize)
        self.pitchBufR = [Float](repeating: 0, count: pitchBufSize)
        self.combBufL = [Float](repeating: 0, count: combSize)
        self.combBufR = [Float](repeating: 0, count: combSize)
        self.echoBufL = [Float](repeating: 0, count: echoSize)
        self.echoBufR = [Float](repeating: 0, count: echoSize)
        self.hallC0L = [Float](repeating: 0, count: hallCombLen0L)
        self.hallC0R = [Float](repeating: 0, count: hallCombLen0R)
        self.hallC1L = [Float](repeating: 0, count: hallCombLen1L)
        self.hallC1R = [Float](repeating: 0, count: hallCombLen1R)
        self.hallC2L = [Float](repeating: 0, count: hallCombLen2L)
        self.hallC2R = [Float](repeating: 0, count: hallCombLen2R)
        self.hallC3L = [Float](repeating: 0, count: hallCombLen3L)
        self.hallC3R = [Float](repeating: 0, count: hallCombLen3R)
        self.hallAp0L = [Float](repeating: 0, count: hallApLen0)
        self.hallAp0R = [Float](repeating: 0, count: hallApLen0)
        self.hallAp1L = [Float](repeating: 0, count: hallApLen1)
        self.hallAp1R = [Float](repeating: 0, count: hallApLen1)
        self.cavC0 = [Float](repeating: 0, count: cavCombLen0)
        self.cavC1 = [Float](repeating: 0, count: cavCombLen1)
        self.cavC2 = [Float](repeating: 0, count: cavCombLen2)
        self.cavC3 = [Float](repeating: 0, count: cavCombLen3)
        self.cavC4 = [Float](repeating: 0, count: cavCombLen4)
        self.cavC5 = [Float](repeating: 0, count: cavCombLen5)
        self.cavAp0 = [Float](repeating: 0, count: cavApLen0)
        self.cavAp1 = [Float](repeating: 0, count: cavApLen1)
        self.cavAp2 = [Float](repeating: 0, count: cavApLen2)
        self.cavDelBuf1 = [Float](repeating: 0, count: cavDelSize)
        self.cavDelBuf2 = [Float](repeating: 0, count: cavDelSize)
        self.cavHpLoopCoeff = exp(-2.0 * Float.pi * 155.0 / fs)
        self.cavLpCombAlpha = 1.0 - exp(-2.0 * Float.pi * 3200.0 / fs)
        self.cavLpEchoAlpha = 1.0 - exp(-2.0 * Float.pi * 2700.0 / fs)
        self.cavOutHpCoeff = exp(-2.0 * Float.pi * 80.0 / fs)
        let eqW0: Float = 2.0 * Float.pi * 720.0 / fs
        let eqQ: Float = 0.65
        let eqA: Float = pow(10.0, 6.5 / 40.0)
        let eqAlpha: Float = sin(eqW0) / (2.0 * eqQ)
        let eqA0: Float = 1.0 + eqAlpha / eqA
        self.cavEqB0 = (1.0 + eqAlpha * eqA) / eqA0
        self.cavEqB1 = (-2.0 * cos(eqW0)) / eqA0
        self.cavEqB2 = (1.0 - eqAlpha * eqA) / eqA0
        self.cavEqA1 = (-2.0 * cos(eqW0)) / eqA0
        self.cavEqA2 = (1.0 - eqAlpha / eqA) / eqA0
        self.laBufL = [Float](repeating: 0, count: laRingSize)
        self.laBufR = [Float](repeating: 0, count: laRingSize)
    }

    func triggerSeekMicroFade() {
        fadeGain = 0.0
    }

    @inline(__always)
    private func readFractional(_ buf: [Float], writeIdx: Int, delaySamples: Float) -> Float {
        let clampedDelay = max(2.0, min(Float(pitchBufSize - 4), delaySamples))
        let readPos = Float(writeIdx) - clampedDelay
        let i0 = Int(floor(readPos))
        let frac = readPos - Float(i0)
        let idx0 = (i0 & pitchMask + pitchBufSize) & pitchMask
        let idx1 = ((i0 + 1) & pitchMask + pitchBufSize) & pitchMask
        return buf[idx0] * (1.0 - frac) + buf[idx1] * frac
    }

    @inline(__always)
    private func smoothAlgebraicClip(_ x: Float, ceiling: Float) -> Float {
        // Bão hòa đèn điện tử mềm (Soft-Tube Analog Saturation): thêm hài bậc 2 + bậc 3 ấm áp, không méo sóng vuông phẳng lì gây nghẹt AGC Discord!
        guard x.isFinite, ceiling > 1e-6 else { return 0 }
        let norm = x / ceiling
        if norm > 12.0 { return ceiling }
        if norm < -12.0 { return -ceiling }
        return tanh(norm) * ceiling
    }

    /// Tiền xử lý Giọng Thu Mic Psychoacoustic Đa Tầng (-6 dB ... +1000 dB MAX):
    /// 1) Lọc 2 tầng 85Hz triệt tiếng gió bụp mic + Smart Downward Expander chống sôi nền lúc nghỉ lấy hơi (ngăn Discord tự bóp nhỏ tiếng!)
    /// 2) Cộng hưởng Độ Trầm Ấm Ngực (95–205Hz Chest Warmth) + Độ Nổi Giọng 2.6kHz giúp giọng nói cực dày, ấm và phóng to xuyên phòng
    /// 3) Đường cong khuếch đại liên tục từ 0 -> +1000 dB (tăng đều mật độ âm lượng, không bị bão hòa sớm ở 60 dB!)
    func applyLiveMicConditioner(
        mono: inout [Float],
        micGainDb: Float,
        voiceBass: Float = 25.0,
        leftOut: inout [Float],
        rightOut: inout [Float]
    ) -> Float {
        let c = micHpCoeff
        var filteredSq: Float = 0
        for i in 0..<960 {
            let x = mono[i].isFinite ? mono[i] : 0
            micHp1State = c * (micHp1State + x - micHp1Prev)
            micHp1Prev = x
            micHp2State = c * (micHp2State + micHp1State - micHp2Prev)
            micHp2Prev = micHp1State
            mono[i] = micHp2State
            filteredSq += micHp2State * micHp2State
        }

        let frameRms = sqrt(filteredSq / 960.0 + 1e-10)
        // Smart Speech Expander: khi đang nói (RMS > 0.0020) mở 100%, khi ngắt chữ hạ nhiễu nền mượt mà để giữ độ động cho Discord
        let targetGate: Float = frameRms > 0.0020 ? 1.0 : max(0.03, frameRms / 0.0020)
        let gateSmooth: Float = targetGate > micGateEnv ? 0.50 : 0.16
        micGateEnv += gateSmooth * (targetGate - micGateEnv)

        let targetAgc: Float
        if frameRms > 0.0018 {
            let desired = 0.36 / max(0.016, frameRms)
            targetAgc = max(1.15, min(micSpeechNormBase * 2.25, desired))
        } else {
            targetAgc = max(1.0, micSpeechNormBase * 0.65)
        }
        let agcSmooth: Float = (targetAgc < micAgcGain) ? 0.32 : 0.16
        micAgcGain += agcSmooth * (targetAgc - micAgcGain)

        let clampedMicDb = max(-12.0, min(1000.0, micGainDb.isFinite ? micGainDb : 28.0))
        // Đường cong cảm nhận liên tục trên toàn dải -12..+1000 dB (không bao giờ bị lì tác dụng khi kéo cao!)
        let normMic: Float = clampedMicDb <= 0 ? 0.0 : log(1.0 + clampedMicDb / 22.0) / log(1.0 + 1000.0 / 22.0)
        let linearPre: Float = clampedMicDb <= 0
            ? AudioDecibels.dbToLinear(clampedMicDb)
            : (1.0 + normMic * 11.5 + pow(normMic, 2.0) * 18.0)
        let stage1Gain = linearPre * micAgcGain * micGateEnv

        // Cộng hưởng Độ Trầm Ấm Giọng (Chest Warmth 110–210Hz) + Độ phóng tai người 2.5kHz
        let chestBoostFactor: Float = max(0.0, min(2.6, voiceBass / 65.0))
        let earPresenceBoost: Float = 0.35 + normMic * 1.45
        let tubeDensityDrive: Float = 1.0 + pow(normMic, 1.45) * 3.2

        let chestAlpha: Float = 1.0 - exp(-2.0 * Float.pi * 195.0 / sampleRate)
        let presAlpha: Float = 1.0 - exp(-2.0 * Float.pi * 1650.0 / sampleRate)
        let deEssAlpha: Float = 0.54 // ~5.8kHz @ 48kHz
        var rawPeak: Float = 0

        for i in 0..<960 {
            let rawSample = mono[i] * stage1Gain
            micChestLpState += chestAlpha * (rawSample - micChestLpState)
            // Tạo hài trầm bậc 2 & 3 giúp giọng nói trầm ấm như mic thu âm chuyên nghiệp kể cả trên loa điện thoại
            let warmChest = (micChestLpState + 0.30 * tanh(micChestLpState * 2.2)) * chestBoostFactor

            micPresLpState += presAlpha * (rawSample - micPresLpState)
            let upperPresence = (rawSample - micPresLpState) * earPresenceBoost

            var v = smoothAlgebraicClip((rawSample + warmChest + upperPresence) * tubeDensityDrive, ceiling: 1.45)
            // Bổ sung hài chẵn nhẹ tạo cảm giác to dày mà không gắt
            v = v + 0.10 * v * (1.0 - min(1.0, abs(v))) * normMic

            deEssLpState += deEssAlpha * (v - deEssLpState)
            let sib = v - deEssLpState
            let sibAbs = abs(sib)
            if sibAbs > deEssEnv {
                deEssEnv += 0.20 * (sibAbs - deEssEnv)
            } else {
                deEssEnv *= 0.993
            }
            let sibGain: Float = (deEssEnv > 0.38) ? (0.38 / deEssEnv) : 1.0
            let cleanVoice = deEssLpState + sib * sibGain

            leftOut[i] = cleanVoice
            rightOut[i] = cleanVoice
            let av = abs(cleanVoice)
            if av > rawPeak { rawPeak = av }
        }
        return min(1.0, rawPeak / 1.25)
    }

    /// Xử lý hiệu ứng Đổi Giọng + 2 Chế Độ Vang (Vang Phòng Thu Hall Reverb & Vang Hút Hang Động 0%...250%) cho cả Giọng nói & Nhạc
    func applyVoiceChanger(
        left: inout [Float],
        right: inout [Float],
        preset: VoiceChangerPreset,
        pitchOffsetSemitones: Float,
        echoAmount: Float,
        reverbStyle: ReverbStyle = .studioHall
    ) {
        let totalSemis = preset.defaultPitchSemitones + pitchOffsetSemitones
        let needPitchShift = abs(totalSemis) > 0.08
        let pitchRatio: Float = needPitchShift ? pow(2.0, totalSemis / 12.0) : 1.0
        let grainSize: Float = 1440.0 // 30ms grain @ 48kHz

        if needPitchShift || preset == .demon {
            let phaseStep = (1.0 - pitchRatio) / grainSize
            let demonStep = (1.0 - pow(2.0, -9.0 / 12.0)) / grainSize

            for i in 0..<960 {
                let inL = left[i]
                let inR = right[i]
                pitchBufL[pitchWriteIdx] = inL
                pitchBufR[pitchWriteIdx] = inR

                pitchPhase += phaseStep
                if pitchPhase >= 1.0 { pitchPhase -= floor(pitchPhase) }
                if pitchPhase < 0.0 { pitchPhase += ceil(-pitchPhase) }

                let p2 = pitchPhase >= 0.5 ? (pitchPhase - 0.5) : (pitchPhase + 0.5)
                let d1 = pitchPhase * grainSize + 4.0
                let d2 = p2 * grainSize + 4.0
                let w1: Float = 0.5 * (1.0 - cos(2.0 * Float.pi * pitchPhase))
                let w2: Float = 1.0 - w1

                var outL = readFractional(pitchBufL, writeIdx: pitchWriteIdx, delaySamples: d1) * w1
                         + readFractional(pitchBufL, writeIdx: pitchWriteIdx, delaySamples: d2) * w2
                var outR = readFractional(pitchBufR, writeIdx: pitchWriteIdx, delaySamples: d1) * w1
                         + readFractional(pitchBufR, writeIdx: pitchWriteIdx, delaySamples: d2) * w2

                if preset == .demon {
                    demonPhase += demonStep
                    if demonPhase >= 1.0 { demonPhase -= floor(demonPhase) }
                    if demonPhase < 0.0 { demonPhase += ceil(-demonPhase) }
                    let dp2 = demonPhase >= 0.5 ? (demonPhase - 0.5) : (demonPhase + 0.5)
                    let dw1: Float = 0.5 * (1.0 - cos(2.0 * Float.pi * demonPhase))
                    let dw2: Float = 1.0 - dw1
                    let subL = readFractional(pitchBufL, writeIdx: pitchWriteIdx, delaySamples: demonPhase * grainSize + 4.0) * dw1
                             + readFractional(pitchBufL, writeIdx: pitchWriteIdx, delaySamples: dp2 * grainSize + 4.0) * dw2
                    let subR = readFractional(pitchBufR, writeIdx: pitchWriteIdx, delaySamples: demonPhase * grainSize + 4.0) * dw1
                             + readFractional(pitchBufR, writeIdx: pitchWriteIdx, delaySamples: dp2 * grainSize + 4.0) * dw2
                    outL = outL * 0.84 + subL * 0.52
                    outR = outR * 0.84 + subR * 0.52
                }

                left[i] = outL
                right[i] = outR
                pitchWriteIdx = (pitchWriteIdx + 1) & pitchMask
            }
        }

        // Robot Metallic Vocoder / Ring Modulator (thông số từ Cloudflare audio_dsp)
        if preset == .robot {
            let step1 = robotStep1
            let step2 = robotStep2
            let combDelay = robotCombDelay
            for i in 0..<960 {
                ringPhase1 += step1
                if ringPhase1 > 2.0 * Float.pi { ringPhase1 -= 2.0 * Float.pi }
                ringPhase2 += step2
                if ringPhase2 > 2.0 * Float.pi { ringPhase2 -= 2.0 * Float.pi }

                let mod = 0.68 * sin(ringPhase1) + 0.32 * sin(ringPhase2)
                let readComb = (combIdx - combDelay + combSize) % combSize
                let cL = left[i] * mod + combBufL[readComb] * 0.46
                let cR = right[i] * mod + combBufR[readComb] * 0.46
                combBufL[combIdx] = max(-1.1, min(1.1, cL))
                combBufR[combIdx] = max(-1.1, min(1.1, cR))
                combIdx = (combIdx + 1) % combSize

                left[i] = cL * 0.95
                right[i] = cR * 0.95
            }
        }

        // Loa Phóng Thanh / Bộ Đàm (Bandpass rõ chữ, phóng xa không vỡ hạt)
        if preset == .megaphone {
            var bpHpL: Float = 0, bpHpR: Float = 0, bpPrevL: Float = 0, bpPrevR: Float = 0
            var bpLpL: Float = 0, bpLpR: Float = 0
            for i in 0..<960 {
                bpHpL = 0.92 * (bpHpL + left[i] - bpPrevL)
                bpPrevL = left[i]
                bpLpL += 0.42 * (bpHpL - bpLpL)
                left[i] = tanh(bpLpL * 2.05)

                bpHpR = 0.92 * (bpHpR + right[i] - bpPrevR)
                bpPrevR = right[i]
                bpLpR += 0.42 * (bpHpR - bpLpR)
                right[i] = tanh(bpLpR * 2.05)
            }
        }

        // 2 Chế độ Vang: Vang Hút Hang Động (Cavern Roar — giống mẫu video) & Vang Phòng Thu (Concert Hall + Ping-Pong Echo)
        let useCavern = (reverbStyle == .cavernRoar || preset == .cavernRoar)
        let clampedEcho = max(0.0, min(2.5, echoAmount.isFinite ? echoAmount : 0.0))
        let effEcho: Float = max(
            clampedEcho,
            preset == .cavernRoar ? 1.75 : (preset == .echoKaraoke ? 0.95 : (preset == .demon ? 0.55 : 0.0))
        )
        if effEcho > 0.01 && useCavern {
            // VANG HÚT HANG ĐỘNG (Cavern Tunnel Roar): 6-Comb Ống Cộng Hưởng (5.81ms..47.2ms) + 3-Allpass + Dual Feedback Delay 185.75ms / 118.15ms / 371.52ms
            let norm: Float = min(2.5, effEcho) / 2.0 // 0.0 ... 1.25
            let combFb: Float = min(0.945, 0.72 + norm * 0.21)
            let loopFb: Float = min(0.915, 0.62 + norm * 0.28)
            let wetGain: Float = min(2.05, 0.78 + norm * 1.05)
            let hpC = cavHpLoopCoeff
            let lpCombA = cavLpCombAlpha
            let lpEchoA = cavLpEchoAlpha
            let outHpC = cavOutHpCoeff
            let eqB0 = cavEqB0, eqB1 = cavEqB1, eqB2 = cavEqB2, eqA1 = cavEqA1, eqA2 = cavEqA2
            let dSize = cavDelSize
            let tap1 = cavTap1Len
            let tap2 = cavTap2Len
            let tap3 = cavTap3Len

            for i in 0..<960 {
                let inL = left[i]
                let inR = right[i]
                let monoIn = 0.5 * (inL + inR)
                let driveIn = tanh(monoIn * 1.48) * 0.48

                // 6 bộ cộng hưởng ống kim loại / hang động song song (ổn định < 1 ở mọi tần số -> 0 hú rít!)
                let co0 = cavC0[cavCIdx0]
                cavCHp0 = hpC * (cavCHp0 + co0 - cavCHpP0); cavCHpP0 = co0
                cavCLp0 += lpCombA * (cavCHp0 - cavCLp0)
                cavC0[cavCIdx0] = tanh(driveIn + cavCLp0 * (combFb * 0.92))
                cavCIdx0 += 1; if cavCIdx0 >= cavCombLen0 { cavCIdx0 = 0 }

                let co1 = cavC1[cavCIdx1]
                cavCHp1 = hpC * (cavCHp1 + co1 - cavCHpP1); cavCHpP1 = co1
                cavCLp1 += lpCombA * (cavCHp1 - cavCLp1)
                cavC1[cavCIdx1] = tanh(driveIn + cavCLp1 * (combFb * 0.96))
                cavCIdx1 += 1; if cavCIdx1 >= cavCombLen1 { cavCIdx1 = 0 }

                let co2 = cavC2[cavCIdx2]
                cavCHp2 = hpC * (cavCHp2 + co2 - cavCHpP2); cavCHpP2 = co2
                cavCLp2 += lpCombA * (cavCHp2 - cavCLp2)
                cavC2[cavCIdx2] = tanh(driveIn + cavCLp2 * (combFb * 0.96))
                cavCIdx2 += 1; if cavCIdx2 >= cavCombLen2 { cavCIdx2 = 0 }

                let co3 = cavC3[cavCIdx3]
                cavCHp3 = hpC * (cavCHp3 + co3 - cavCHpP3); cavCHpP3 = co3
                cavCLp3 += lpCombA * (cavCHp3 - cavCLp3)
                cavC3[cavCIdx3] = tanh(driveIn + cavCLp3 * (combFb * 0.97))
                cavCIdx3 += 1; if cavCIdx3 >= cavCombLen3 { cavCIdx3 = 0 }

                let co4 = cavC4[cavCIdx4]
                cavCHp4 = hpC * (cavCHp4 + co4 - cavCHpP4); cavCHpP4 = co4
                cavCLp4 += lpCombA * (cavCHp4 - cavCLp4)
                cavC4[cavCIdx4] = tanh(driveIn + cavCLp4 * combFb)
                cavCIdx4 += 1; if cavCIdx4 >= cavCombLen4 { cavCIdx4 = 0 }

                let co5 = cavC5[cavCIdx5]
                cavCHp5 = hpC * (cavCHp5 + co5 - cavCHpP5); cavCHpP5 = co5
                cavCLp5 += lpCombA * (cavCHp5 - cavCLp5)
                cavC5[cavCIdx5] = tanh(driveIn + cavCLp5 * combFb)
                cavCIdx5 += 1; if cavCIdx5 >= cavCombLen5 { cavCIdx5 = 0 }

                let cSum = co0 * 0.24 + (co1 + co2 + co3 + co4 + co5) * 0.19

                // 3 tầng khuếch tán All-Pass nối tiếp làm dày tường vang hang động
                let b0 = cavAp0[cavApIdx0]; let a0In = cSum + b0 * 0.50; cavAp0[cavApIdx0] = a0In; let a0Out = b0 - a0In * 0.50
                cavApIdx0 += 1; if cavApIdx0 >= cavApLen0 { cavApIdx0 = 0 }

                let b1 = cavAp1[cavApIdx1]; let a1In = a0Out + b1 * 0.50; cavAp1[cavApIdx1] = a1In; let a1Out = b1 - a1In * 0.50
                cavApIdx1 += 1; if cavApIdx1 >= cavApLen1 { cavApIdx1 = 0 }

                let b2 = cavAp2[cavApIdx2]; let a2In = a1Out + b2 * 0.50; cavAp2[cavApIdx2] = a2In; let apSig = b2 - a2In * 0.50
                cavApIdx2 += 1; if cavApIdx2 >= cavApLen2 { cavApIdx2 = 0 }

                // Vòng lặp nhịp kép 185.75ms + 118.15ms + hài bậc 2 371.52ms bão hòa mềm trong vòng lặp
                let r1 = (cavDelWIdx - tap1 + dSize) % dSize
                let r2 = (cavDelWIdx - tap2 + dSize) % dSize
                let r3 = (cavDelWIdx - tap3 + dSize) % dSize
                let t1 = cavDelBuf1[r1]
                let t2 = cavDelBuf2[r2]
                let t3 = cavDelBuf1[r3]

                cavDHp1 = hpC * (cavDHp1 + t1 - cavDHpP1); cavDHpP1 = t1
                cavDLp1 += lpEchoA * (cavDHp1 - cavDLp1)
                cavDHp2 = hpC * (cavDHp2 + t2 - cavDHpP2); cavDHpP2 = t2
                cavDLp2 += lpEchoA * (cavDHp2 - cavDLp2)

                cavDelBuf1[cavDelWIdx] = tanh((apSig * 0.54 + driveIn * 0.45) + (cavDLp1 * 0.72 + cavDLp2 * 0.25) * loopFb)
                cavDelBuf2[cavDelWIdx] = tanh((apSig * 0.46 + driveIn * 0.30) + (cavDLp2 * 0.65 + cavDLp1 * 0.32) * (loopFb * 0.94))
                cavDelWIdx += 1; if cavDelWIdx >= dSize { cavDelWIdx = 0 }

                let rawWet = apSig * 0.64 + cavDLp1 * 0.80 + cavDLp2 * 0.38 + t3 * 0.32
                cavOutHp = outHpC * (cavOutHp + rawWet - cavOutHpP); cavOutHpP = rawWet

                // Bộ lọc âm vòm ống 720Hz đặt ngoài vòng lặp (tạo chất vang gầm dày mà 0% hú rít)
                let eqY = eqB0 * cavOutHp + eqB1 * cavEqX1 + eqB2 * cavEqX2 - eqA1 * cavEqY1 - eqA2 * cavEqY2
                cavEqX2 = cavEqX1; cavEqX1 = cavOutHp
                cavEqY2 = cavEqY1; cavEqY1 = eqY
                let shapedWet = tanh(eqY * 1.22) * wetGain

                // Tập trung lực tâm (92% Center Roar + 8% chiều sâu L/R nhẹ từ apSig/t2)
                let sideHint = (cavDLp1 - cavDLp2) * 0.08 * wetGain
                left[i] = inL * 0.88 + shapedWet + sideHint
                right[i] = inR * 0.88 + shapedWet - sideHint
            }
        } else if effEcho > 0.01 {
            let delayL = echoDelayL
            let delayR = echoDelayR
            let normE = min(2.0, effEcho)
            let hallFb: Float = min(0.885, 0.54 + normE * 0.17)
            let hallDamp: Float = 0.34 // Lọc mượt ~4.2kHz giúp đuôi vang ấm dày, không chói gắt âm S/X
            let hallInvDamp: Float = 1.0 - hallDamp
            let echoFb: Float = min(0.70, 0.24 + normE * 0.22)
            let hallWet: Float = min(0.96, normE * 0.50)
            let echoWet: Float = min(0.78, normE * 0.38)
            let apGain: Float = 0.50

            for i in 0..<960 {
                let inL = left[i]
                let inR = right[i]
                // Tín hiệu nạp vào buồng vang giới hạn nhẹ để đuôi vang luôn trong trẻo
                let revInL = tanh(inL * 0.75) * 0.42
                let revInR = tanh(inR * 0.75) * 0.42

                // 4 bộ lọc lược song song (Parallel Schroeder Combs) với độ trễ nguyên tố lệch pha Trái/Phải tạo không gian vòm 3D
                let c0OutL = hallC0L[hIdx0L]; hLp0L = c0OutL * hallInvDamp + hLp0L * hallDamp
                hallC0L[hIdx0L] = revInL + hLp0L * hallFb
                hIdx0L += 1; if hIdx0L >= hallCombLen0L { hIdx0L = 0 }

                let c0OutR = hallC0R[hIdx0R]; hLp0R = c0OutR * hallInvDamp + hLp0R * hallDamp
                hallC0R[hIdx0R] = revInR + hLp0R * hallFb
                hIdx0R += 1; if hIdx0R >= hallCombLen0R { hIdx0R = 0 }

                let c1OutL = hallC1L[hIdx1L]; hLp1L = c1OutL * hallInvDamp + hLp1L * hallDamp
                hallC1L[hIdx1L] = revInL + hLp1L * hallFb
                hIdx1L += 1; if hIdx1L >= hallCombLen1L { hIdx1L = 0 }

                let c1OutR = hallC1R[hIdx1R]; hLp1R = c1OutR * hallInvDamp + hLp1R * hallDamp
                hallC1R[hIdx1R] = revInR + hLp1R * hallFb
                hIdx1R += 1; if hIdx1R >= hallCombLen1R { hIdx1R = 0 }

                let c2OutL = hallC2L[hIdx2L]; hLp2L = c2OutL * hallInvDamp + hLp2L * hallDamp
                hallC2L[hIdx2L] = revInL + hLp2L * hallFb
                hIdx2L += 1; if hIdx2L >= hallCombLen2L { hIdx2L = 0 }

                let c2OutR = hallC2R[hIdx2R]; hLp2R = c2OutR * hallInvDamp + hLp2R * hallDamp
                hallC2R[hIdx2R] = revInR + hLp2R * hallFb
                hIdx2R += 1; if hIdx2R >= hallCombLen2R { hIdx2R = 0 }

                let c3OutL = hallC3L[hIdx3L]; hLp3L = c3OutL * hallInvDamp + hLp3L * hallDamp
                hallC3L[hIdx3L] = revInL + hLp3L * hallFb
                hIdx3L += 1; if hIdx3L >= hallCombLen3L { hIdx3L = 0 }

                let c3OutR = hallC3R[hIdx3R]; hLp3R = c3OutR * hallInvDamp + hLp3R * hallDamp
                hallC3R[hIdx3R] = revInR + hLp3R * hallFb
                hIdx3R += 1; if hIdx3R >= hallCombLen3R { hIdx3R = 0 }

                let combSumL = (c0OutL + c1OutL + c2OutL + c3OutL) * 0.42
                let combSumR = (c0OutR + c1OutR + c2OutR + c3OutR) * 0.42

                // 2 tầng khuếch tán All-Pass nối tiếp làm mịn hoàn toàn hạt vang thành vòm Đại Sảnh mượt mà
                let b0L = hallAp0L[hApIdx0]
                let ap0InL = combSumL + b0L * apGain
                hallAp0L[hApIdx0] = ap0InL
                let ap0OutL = b0L - ap0InL * apGain

                let b0R = hallAp0R[hApIdx0]
                let ap0InR = combSumR + b0R * apGain
                hallAp0R[hApIdx0] = ap0InR
                let ap0OutR = b0R - ap0InR * apGain
                hApIdx0 += 1; if hApIdx0 >= hallApLen0 { hApIdx0 = 0 }

                let b1L = hallAp1L[hApIdx1]
                let ap1InL = ap0OutL + b1L * apGain
                hallAp1L[hApIdx1] = ap1InL
                let hallOutL = b1L - ap1InL * apGain

                let b1R = hallAp1R[hApIdx1]
                let ap1InR = ap0OutR + b1R * apGain
                hallAp1R[hApIdx1] = ap1InR
                let hallOutR = b1R - ap1InR * apGain
                hApIdx1 += 1; if hApIdx1 >= hallApLen1 { hApIdx1 = 0 }

                // Stereo Ping-Pong Karaoke Echo (đảo tai Trái <-> Phải có lọc ấm chống chói)
                let rIdxL = (echoIdx - delayL + echoSize) % echoSize
                let rIdxR = (echoIdx - delayR + echoSize) % echoSize
                let rawDelL = echoBufL[rIdxL]
                let rawDelR = echoBufR[rIdxR]
                echoDampL = rawDelL * 0.68 + echoDampL * 0.32
                echoDampR = rawDelR * 0.68 + echoDampR * 0.32

                echoBufL[echoIdx] = tanh(inL * 0.85 + echoDampR * echoFb)
                echoBufR[echoIdx] = tanh(inR * 0.85 + echoDampL * echoFb)
                echoIdx += 1; if echoIdx >= echoSize { echoIdx = 0 }

                // Giữ nguyên lực giọng gốc 100% ở tiền cảnh + phủ lớp vòm Hall Reverb & Echo dày phía sau
                left[i] = inL + hallOutL * hallWet + echoDampL * echoWet
                right[i] = inR + hallOutR * hallWet + echoDampR * echoWet
            }
        }
    }

    /// Studio Psychoacoustic Mastering 3-Band + Continuous 0..+1000 dB Loudness Maximizer + 1.5ms Lookahead True-Peak Limiter:
    /// Khắc phục triệt để hiện tượng "chưa to hoặc kéo quá to bị nghẹt không tác dụng":
    /// - Đường cong cảm nhận liên tục từ 0 -> +1000 dB (không bão hòa sớm ở +60 dB, không khuếch đại nhiễu nền lúc lặng tiếng tránh bị AGC Discord bóp nhỏ!)
    /// - Tạo hài âm trầm (Upper-Bass Harmonic Exciter 85–190Hz) + Cộng hưởng nhạy tai người Fletcher-Munson (2.0–3.8kHz) giúp nghe TO GẤP ĐÔI - GẤP BA thực chất!
    func applyMasterLoudnessAndStereoPan(
        left: inout [Float],
        right: inout [Float],
        volume: Float,
        boostDb: Float,
        bassAmount: Float,
        vocalClarity: Float = 1.35,
        isCleanMode: Bool,
        isMaxMode: Bool,
        audioFX: SpamAudioFX,
        earMode: StereoEarMode,
        manualPan: Float,
        auto8DSpeedHz: Float = 0.22
    ) -> (level: Float, outputDbFS: Float) {
        let isIntentionalDistort = (audioFX == .earrape)
        let safeBoostDb = max(-12.0, min(1000.0, boostDb.isFinite ? boostDb : 0.0))
        let extraDb: Float = isIntentionalDistort ? 65.0 : (isMaxMode ? 35.0 : 0.0)
        let effectiveDb = min(1065.0, safeBoostDb + extraDb)

        // 1. Sub-Rumble High-Pass (40Hz cắt hạ âm ăn cắp công suất; Clean Mode lọc tập trung lời 135Hz-11kHz) + Đo RMS đầu vào
        let hpCoeff: Float = isCleanMode ? 0.981 : musicHpCoeff
        var inSumSq: Float = 0
        for i in 0..<960 {
            let xL = left[i].isFinite ? left[i] : 0
            let xR = right[i].isFinite ? right[i] : 0
            subHpStateL = hpCoeff * (subHpStateL + xL - subPrevInL)
            subPrevInL = xL
            subHpStateR = hpCoeff * (subHpStateR + xR - subPrevInR)
            subPrevInR = xR

            let fL: Float
            let fR: Float
            if isCleanMode {
                cleanLpStateL += 0.78 * (subHpStateL - cleanLpStateL)
                cleanLpStateR += 0.78 * (subHpStateR - cleanLpStateR)
                fL = cleanLpStateL
                fR = cleanLpStateR
            } else {
                fL = subHpStateL
                fR = subHpStateR
            }
            left[i] = fL
            right[i] = fR
            inSumSq += 0.5 * (fL * fL + fR * fR)
        }

        let inRms = sqrt(inSumSq / 960.0 + 1e-12)
        let rmsSmooth: Float = inRms > loudnessRmsEnv ? 0.35 : 0.08
        loudnessRmsEnv += rmsSmooth * (inRms - loudnessRmsEnv)

        // Smart Silence Gate: khi tín hiệu thật sự lặng (< -56 dBFS), hạ bớt khuếch đại dư thừa để không biến nhiễu nền thành sóng vuông làm Discord tự giảm âm!
        let dynamicSignalGate: Float = inRms > 0.0016 ? 1.0 : max(0.04, inRms / 0.0016)

        // Đường cong khuếch đại liên tục suốt từ 0..1000 dB (mỗi nấc kéo 50 -> 200 -> 500 -> 1000 dB đều tăng lực đấm & độ dày rõ rệt!)
        let normDrive: Float = effectiveDb <= 0 ? 0.0 : log(1.0 + effectiveDb / 24.0) / log(1.0 + 1065.0 / 24.0)
        let baseLin: Float = effectiveDb <= 0
            ? AudioDecibels.dbToLinear(effectiveDb)
            : (1.0 + normDrive * 14.5 + pow(normDrive, 2.15) * 32.0)

        // Chuẩn hóa năng lượng thông minh: bài nhạc/mic nhỏ được nâng lên tự động trước khi qua tầng nén công suất
        let autoLevelLift: Float = inRms > 0.0025 ? min(2.6, max(1.0, 0.24 / max(0.06, loudnessRmsEnv))) : 1.0
        let safeVol = max(0.0, min(8.0, volume.isFinite ? volume : 1.0))
        let totalDriveLin = safeVol * (1.0 + (baseLin - 1.0) * dynamicSignalGate) * autoLevelLift

        // 2. Hệ số khuếch đại Psychoacoustic cho 3 dải tần độc lập
        let clampedBass = max(0.0, min(200.0, bassAmount.isFinite ? bassAmount : 0.0))
        let bassUser = (clampedBass / 52.0) + (audioFX == .bassBoost ? 1.25 : 0.0) + (isMaxMode ? 0.60 : 0.0)
        let lowGain: Float = max(0.45, 1.08 + bassUser) * min(totalDriveLin, 22.0)
        let bassHarmonicMix: Float = min(0.65, 0.16 + (clampedBass / 200.0) * 0.42 + normDrive * 0.15)

        let clarityClamped = max(0.35, min(2.5, vocalClarity.isFinite ? vocalClarity : 1.35))
        let midCoreDrive: Float = clarityClamped * totalDriveLin * (isMaxMode ? 1.38 : 1.12)
        // Đẩy mạnh dải nhạy nhất của tai người 1.6kHz–3.8kHz tỷ lệ thuận với thanh dB để tiếng phóng cực to, găm thẳng vào tai!
        let vocalPresenceBoost: Float = (max(0.0, clarityClamped - 0.55) * 0.95 + normDrive * 1.65 + pow(normDrive, 2.0) * 1.45) * min(totalDriveLin, 28.0)

        // Dải Siêu Cao (> 4.5kHz) giữ sáng mịn, khóa trần nhiễu gió
        let highAirDrive: Float = (1.0 + max(0.0, clarityClamped - 1.0) * 0.38 + normDrive * 0.45) * min(totalDriveLin, 12.0)

        // Tầng nén mật độ đèn (Tube Harmonic Maximizer) tăng dần mượt mà từ 0 -> 1000 dB
        let midDensityStage: Float = 1.0 + pow(normDrive, 1.35) * 2.85 + (isMaxMode ? 0.55 : 0.0)

        let ceiling: Float = min(0.9985, max(limiterCeiling, 0.975 + normDrive * 0.023))
        let lowSatCeiling: Float = min(0.84, 0.62 + (clampedBass / 200.0) * 0.20)
        let midSatCeiling: Float = 0.994
        let highSatCeiling: Float = 0.46

        let step8D: Float = 2.0 * Float.pi * auto8DSpeedHz / sampleRate
        let laLen = lookaheadSamples
        let limAttackCoeff: Float = min(0.38, 2.6 / Float(max(12, laLen)))
        let limReleaseCoeff: Float = 0.99935

        var peakAbs: Float = 0
        var outSumSq: Float = 0

        for i in 0..<960 {
            if fadeGain < 1.0 {
                fadeGain = min(1.0, fadeGain + 0.004)
            }

            let inL = left[i] * fadeGain
            let inR = right[i] * fadeGain

            var sL: Float
            var sR: Float

            if isIntentionalDistort {
                let dL = smoothAlgebraicClip(inL * totalDriveLin * 2.2, ceiling: 1.35) * (1.5 + normDrive * 4.5)
                let dR = smoothAlgebraicClip(inR * totalDriveLin * 2.2, ceiling: 1.35) * (1.5 + normDrive * 4.5)
                sL = tanh(min(8.0, max(-8.0, dL))) * ceiling
                sR = tanh(min(8.0, max(-8.0, dR))) * ceiling
            } else {
                xoLowL += lowXoAlpha * (inL - xoLowL)
                xoLowR += lowXoAlpha * (inR - xoLowR)
                xoHighL += highXoAlpha * (inL - xoHighL)
                xoHighR += highXoAlpha * (inR - xoHighR)

                let rawMidL = xoHighL - xoLowL
                let rawMidR = xoHighR - xoLowR
                let rawHighL = inL - xoHighL
                let rawHighR = inR - xoHighR

                xoPresL += presenceXoAlpha * (rawMidL - xoPresL)
                xoPresR += presenceXoAlpha * (rawMidR - xoPresR)
                let presL = rawMidL - xoPresL
                let presR = rawMidR - xoPresR

                // Psychoacoustic Bass Exciter: bổ sung hài bậc 2 & 3 lên dải trầm để Bass đập sâu & rõ trên mọi tai nghe/loa!
                let drivenLowL = xoLowL * lowGain
                let drivenLowR = xoLowR * lowGain
                let excLowL = drivenLowL + bassHarmonicMix * (tanh(drivenLowL * 1.8) + 0.22 * drivenLowL * min(1.5, abs(drivenLowL)))
                let excLowR = drivenLowR + bassHarmonicMix * (tanh(drivenLowR * 1.8) + 0.22 * drivenLowR * min(1.5, abs(drivenLowR)))
                let shapedLowL = smoothAlgebraicClip(excLowL, ceiling: lowSatCeiling)
                let shapedLowR = smoothAlgebraicClip(excLowR, ceiling: lowSatCeiling)

                var shapedMidL = smoothAlgebraicClip(rawMidL * midCoreDrive + presL * vocalPresenceBoost, ceiling: midSatCeiling)
                var shapedMidR = smoothAlgebraicClip(rawMidR * midCoreDrive + presR * vocalPresenceBoost, ceiling: midSatCeiling)
                if midDensityStage > 1.01 {
                    shapedMidL = smoothAlgebraicClip(shapedMidL * midDensityStage, ceiling: midSatCeiling)
                    shapedMidR = smoothAlgebraicClip(shapedMidR * midDensityStage, ceiling: midSatCeiling)
                }

                let shapedHighL = smoothAlgebraicClip(rawHighL * highAirDrive, ceiling: highSatCeiling)
                let shapedHighR = smoothAlgebraicClip(rawHighR * highAirDrive, ceiling: highSatCeiling)

                let masterPostGain: Float = 1.16 + normDrive * 0.42
                sL = smoothAlgebraicClip((shapedLowL + shapedMidL + shapedHighL) * masterPostGain, ceiling: 1.05)
                sR = smoothAlgebraicClip((shapedLowR + shapedMidR + shapedHighR) * masterPostGain, ceiling: 1.05)
            }

            // 3. Định vị Tai Trái / Giữa / Tai Phải / 8D Stereo
            let pan: Float
            switch earMode {
            case .left:
                pan = -1.0
            case .center:
                pan = 0.0
            case .right:
                pan = 1.0
            case .auto8D:
                autoPanPhase += step8D
                if autoPanPhase > 2.0 * Float.pi { autoPanPhase -= 2.0 * Float.pi }
                pan = sin(autoPanPhase)
            case .custom:
                pan = max(-1.0, min(1.0, manualPan))
            }

            if abs(pan) > 0.005 {
                let monoSum = (sL + sR) * 0.60
                let absP = abs(pan)
                let baseL = sL * (1.0 - absP) + monoSum * absP
                let baseR = sR * (1.0 - absP) + monoSum * absP
                if pan < 0 {
                    sL = baseL * (1.0 + absP * 0.26)
                    sR = baseR * max(0.0, 1.0 + pan)
                } else {
                    sL = baseL * max(0.0, 1.0 - pan)
                    sR = baseR * (1.0 + absP * 0.26)
                }
            }

            // 4. Bộ Giới Hạn Nhìn Trước True-Peak Lookahead Brickwall Limiter @ 0.9985 (-0.013 dBFS)
            let incomingPeak = max(abs(sL), abs(sR))
            let neededGain: Float = (incomingPeak > ceiling) ? (ceiling / incomingPeak) : 1.0
            if neededGain < limGain {
                limGain += limAttackCoeff * (neededGain - limGain)
            } else {
                limGain = min(1.0, limGain / limReleaseCoeff + 0.00045 * (1.0 - limGain))
            }

            laBufL[laWriteIdx] = sL
            laBufR[laWriteIdx] = sR
            let delayedIdx = (laWriteIdx - laLen + laRingSize) & laRingMask
            let dL = laBufL[delayedIdx]
            let dR = laBufR[delayedIdx]
            laWriteIdx = (laWriteIdx + 1) & laRingMask

            let delayedPeak = max(abs(dL), abs(dR))
            if delayedPeak * limGain > ceiling && delayedPeak > 1e-6 {
                limGain = ceiling / delayedPeak
            }

            let outL = dL * limGain
            let outR = dR * limGain
            left[i] = outL
            right[i] = outR

            let m = max(abs(outL), abs(outR))
            if m > peakAbs { peakAbs = m }
            outSumSq += 0.5 * (outL * outL + outR * outR)
        }

        let outRms = sqrt(outSumSq / 960.0 + 1e-12)
        let outDbFS = max(-60.0, min(0.0, 20.0 * log10(max(1e-3, max(outRms * 1.18, peakAbs * 0.88)))))
        return (min(1.0, peakAbs), outDbFS)
    }
}


// ==============================================================================
// MARK: - THREAD-SAFE SESSION & REALTIME MUSIC STATE BOXES (ZERO MAINACTOR STALL)
// ==============================================================================

final class ThreadSafeVoiceSessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [VoiceGatewaySession] = []

    func set(_ list: [VoiceGatewaySession]) {
        lock.lock()
        items = list
        lock.unlock()
    }

    func get() -> [VoiceGatewaySession] {
        lock.lock()
        let copy = items
        lock.unlock()
        return copy
    }
}

final class RealtimeMusicEngineState: @unchecked Sendable {
    private let lock = NSLock()

    struct Config {
        var sourceMode: AudioSourceMode = .musicOnly
        var isPaused: Bool = false
        var isMicMuted: Bool = false
        var autoDuckMusic: Bool = true
        var volume: Float = 1.0
        var boostDb: Float = 0.0
        var micGainDb: Float = 24.0
        var micNoiseGate: Float = 0.0004
        var bassAmount: Float = 0.0
        var vocalClarity: Float = 1.35
        var isCleanMode: Bool = false
        var isMaxMode: Bool = false
        var playbackSpeed: Float = 1.0
        var audioFX: SpamAudioFX = .normal
        var voicePreset: VoiceChangerPreset = .normal
        var pitchSemitones: Float = 0.0
        var echoAmount: Float = 0.0
        var reverbStyle: ReverbStyle = .studioHall
        var earMode: StereoEarMode = .center
        var manualPan: Float = 0.0
        var decoder: AudioTrackDecoder? = nil
        var trackGeneration: UInt64 = 0
        var sessions: [VoiceGatewaySession] = []
    }

    private var cfg = Config()
    private var pendingSeekSample: Double? = nil
    private var stopRequested: Bool = false

    func resetForStart(_ block: (inout Config) -> Void) {
        lock.lock()
        stopRequested = false
        pendingSeekSample = 0
        block(&cfg)
        lock.unlock()
    }

    func update(_ block: (inout Config) -> Void) {
        lock.lock()
        block(&cfg)
        lock.unlock()
    }

    func requestSeek(sampleIndex: Double) {
        lock.lock()
        pendingSeekSample = max(0, sampleIndex)
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        stopRequested = true
        cfg.sessions = []
        lock.unlock()
    }

    func pollTick() -> (shouldStop: Bool, seekSample: Double?, config: Config) {
        lock.lock()
        let stop = stopRequested
        let seek = pendingSeekSample
        pendingSeekSample = nil
        let snap = cfg
        lock.unlock()
        return (stop, seek, snap)
    }
}

// ==============================================================================
// MARK: - REAL-TIME MACH PACED CLOCK HELPER (CHỐNG GIẬT TIẾNG 100% — 20.000ms)
// ==============================================================================

enum MachRealtimeClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&info)
        return info
    }()

    @inline(__always)
    static func nanosToAbs(_ nanos: UInt64) -> UInt64 {
        let denom = UInt64(max(1, timebase.denom))
        let numer = UInt64(max(1, timebase.numer))
        let (hi, lo) = nanos.multipliedFullWidth(by: denom)
        return numer > 0 ? ((hi == 0) ? (lo / numer) : UInt64((Double(nanos) * Double(denom)) / Double(numer))) : nanos
    }

    @inline(__always)
    static func absToNanos(_ absTicks: UInt64) -> UInt64 {
        let numer = UInt64(max(1, timebase.numer))
        let denom = UInt64(max(1, timebase.denom))
        let (hi, lo) = absTicks.multipliedFullWidth(by: numer)
        return (hi == 0) ? (lo / denom) : UInt64((Double(absTicks) * Double(numer)) / Double(denom))
    }
}

// ==============================================================================
// MARK: - PARALLEL LIVE MIC FOR TREO ROOM 24/7 (NÓI QUA MIC VÀO PHÒNG ĐANG TREO)
// ==============================================================================

final class TreoRoomLiveMicParams: @unchecked Sendable {
    private let lock = NSLock()
    private var _micGainDb: Float = 24.0
    private var _boostDb: Float = 20.0
    private var _bass: Float = 20.0
    private var _vocalClarity: Float = 1.35
    private var _noiseGate: Float = 0.0004
    private var _isMaxMode: Bool = false
    private var _isMuted: Bool = false
    private var _voicePreset: VoiceChangerPreset = .normal
    private var _pitchSemis: Float = 0.0
    private var _echoAmt: Float = 0.0
    private var _reverbStyle: ReverbStyle = .studioHall
    private var _earMode: StereoEarMode = .center
    private var _manualPan: Float = 0.0

    struct Snapshot {
        let micGainDb: Float
        let boostDb: Float
        let bass: Float
        let vocalClarity: Float
        let noiseGate: Float
        let isMaxMode: Bool
        let isMuted: Bool
        let voicePreset: VoiceChangerPreset
        let pitchSemis: Float
        let echoAmt: Float
        let reverbStyle: ReverbStyle
        let earMode: StereoEarMode
        let manualPan: Float
    }

    func update(_ block: (inout SnapshotMutable) -> Void) {
        lock.lock()
        var m = SnapshotMutable(
            micGainDb: _micGainDb, boostDb: _boostDb, bass: _bass, vocalClarity: _vocalClarity, noiseGate: _noiseGate,
            isMaxMode: _isMaxMode, isMuted: _isMuted, voicePreset: _voicePreset,
            pitchSemis: _pitchSemis, echoAmt: _echoAmt, reverbStyle: _reverbStyle, earMode: _earMode, manualPan: _manualPan
        )
        block(&m)
        _micGainDb = m.micGainDb; _boostDb = m.boostDb; _bass = m.bass; _vocalClarity = m.vocalClarity; _noiseGate = m.noiseGate
        _isMaxMode = m.isMaxMode; _isMuted = m.isMuted; _voicePreset = m.voicePreset
        _pitchSemis = m.pitchSemis; _echoAmt = m.echoAmt; _reverbStyle = m.reverbStyle; _earMode = m.earMode; _manualPan = m.manualPan
        lock.unlock()
    }

    struct SnapshotMutable {
        var micGainDb: Float
        var boostDb: Float
        var bass: Float
        var vocalClarity: Float
        var noiseGate: Float
        var isMaxMode: Bool
        var isMuted: Bool
        var voicePreset: VoiceChangerPreset
        var pitchSemis: Float
        var echoAmt: Float
        var reverbStyle: ReverbStyle
        var earMode: StereoEarMode
        var manualPan: Float
    }

    func read() -> Snapshot {
        lock.lock()
        let s = Snapshot(
            micGainDb: _micGainDb, boostDb: _boostDb, bass: _bass, vocalClarity: _vocalClarity, noiseGate: _noiseGate,
            isMaxMode: _isMaxMode, isMuted: _isMuted, voicePreset: _voicePreset,
            pitchSemis: _pitchSemis, echoAmt: _echoAmt, reverbStyle: _reverbStyle, earMode: _earMode, manualPan: _manualPan
        )
        lock.unlock()
        return s
    }
}

@MainActor
final class TreoRoomLiveMicManager: ObservableObject {
    static let shared = TreoRoomLiveMicManager()

    @Published var isEnabled: Bool = false
    @Published var isMuted: Bool = false {
        didSet {
            syncParams()
            handleMuteHardwareSync()
        }
    }
    @Published var micGainDb: Float = 32.0 { didSet { syncParams() } }       // -6 dB ... +1000 dB (Pre-Amp Mic)
    @Published var boostDb: Float = 35.0 { didSet { syncParams() } }         // 0 dB ... +1000 dB (Công suất đẩy phòng)
    @Published var bassAmount: Float = 45.0 { didSet { syncParams() } }      // 0 ... 200 (Độ trầm ấm giọng)
    @Published var vocalClarity: Float = 1.45 { didSet { syncParams() } }    // 50% ... 240%
    @Published var isMaxMode: Bool = false { didSet { syncParams() } }
    @Published var voicePreset: VoiceChangerPreset = .normal { didSet { syncParams() } }
    @Published var pitchSemitones: Float = 0.0 { didSet { syncParams() } }
    @Published var echoAmount: Float = 0.35 { didSet { syncParams() } }      // 0.0 ... 2.5 (0% ... 250% Vang)
    @Published var reverbStyle: ReverbStyle = .studioHall { didSet { syncParams() } }
    @Published var earMode: StereoEarMode = .center { didSet { syncParams() } }
    @Published var manualPan: Float = 0.0 { didSet { syncParams() } }
    @Published var inputLevel: Float = 0.0
    @Published var outputDbFS: Float = -60.0
    @Published var errorMessage: String? = nil

    private final class AtomicStopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        func set(_ value: Bool) {
            lock.lock()
            stopped = value
            lock.unlock()
        }
        func get() -> Bool {
            lock.lock()
            let v = stopped
            lock.unlock()
            return v
        }
    }

    private let rtParams = TreoRoomLiveMicParams()
    private var workerThread: Thread?
    private let stopFlag = AtomicStopFlag()
    private var wantsEnabled = false
    private var previousRoomMute: Bool? = nil

    private init() {
        syncParams()
    }

    private func syncParams() {
        let mg = micGainDb, bm = boostDb, ba = bassAmount, vc = vocalClarity
        let mx = isMaxMode, mt = isMuted, vp = voicePreset
        let ps = pitchSemitones, ec = echoAmount, rs = reverbStyle, em = earMode, mp = manualPan
        rtParams.update { s in
            s.micGainDb = mg
            s.boostDb = bm
            s.bass = ba
            s.vocalClarity = vc
            s.isMaxMode = mx
            s.isMuted = mt
            s.voicePreset = vp
            s.pitchSemis = ps
            s.echoAmt = ec
            s.reverbStyle = rs
            s.earMode = em
            s.manualPan = mp
        }
    }

    private func handleMuteHardwareSync() {
        guard isEnabled else { return }
        if isMuted {
            inputLevel = 0
            if !(MusicStreamManager.shared.isPlaying && !MusicStreamManager.shared.isPaused && !MusicStreamManager.shared.isMicMuted && MusicStreamManager.shared.sourceMode.usesMicrophone) {
                LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: true)
            }
        } else if VoiceRoomManager.shared.isRunning {
            try? LiveMicCaptureEngine.shared.startCapture()
        }
    }

    func setLiveMicEnabled(_ on: Bool) {
        if on {
            startInTreoRoom()
        } else {
            stopInTreoRoom()
        }
    }

    private func startInTreoRoom() {
        let room = VoiceRoomManager.shared
        guard room.isRunning, !room.sessions.isEmpty else {
            errorMessage = "Hãy bấm Bắt Đầu Treo Room trước khi bật Nói Qua Mic!"
            wantsEnabled = false
            isEnabled = false
            return
        }
        if MusicStreamManager.shared.isPlaying && MusicStreamManager.shared.sourceMode.usesMicrophone {
            errorMessage = "Mic đang được sử dụng bên tab Xả Mic & Nhạc."
            wantsEnabled = false
            isEnabled = false
            return
        }

        wantsEnabled = true
        Task { @MainActor in
            // Bắt buộc xác thực quyền chức năng Nói Qua Mic (live_mic) trên Cloudflare trước khi thu & phát!
            let authorized = await LicenseManager.shared.authorizeFeature(.liveMic)
            guard authorized, let dspCfg = RemoteFeatureVault.shared.audioDspConfig(scope: .liveMic) else {
                self.errorMessage = "Server Cloudflare từ chối xác thực quyền Nói Qua Mic!"
                self.wantsEnabled = false
                self.isEnabled = false
                return
            }

            let granted = await LiveMicCaptureEngine.requestPermission()
            guard granted else {
                self.errorMessage = "Chưa cấp quyền Microphone trong Cài đặt iPhone!"
                self.wantsEnabled = false
                self.isEnabled = false
                return
            }
            // Kiểm tra lại phòng trường hợp người dùng đã tắt Treo Room trong lúc chờ cấp quyền!
            guard self.wantsEnabled, room.isRunning, !room.sessions.isEmpty else {
                self.wantsEnabled = false
                self.isEnabled = false
                LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: true)
                return
            }
            if !self.isMuted {
                do {
                    try LiveMicCaptureEngine.shared.startCapture()
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.wantsEnabled = false
                    self.isEnabled = false
                    return
                }
            }

            self.errorMessage = nil
            self.isEnabled = true
            self.previousRoomMute = room.selfMute
            if room.selfMute {
                room.updateToggles(mute: false, deaf: room.selfDeaf, video: room.selfVideo)
            }
            room.setSpeaking(true)
            for s in room.sessions where s.isVoiceUDPReady {
                s.primeSpeakingChannel()
            }
            room.addLog("🎙️ Đã xác thực Cloudflare & BẬT Nói Qua Mic 192kbps rõ lời không rè!")
            self.launchRealtimeWorker(dspConfig: dspCfg)
        }
    }

    func stopInTreoRoom(restoreSession: Bool = true) {
        wantsEnabled = false
        stopFlag.set(true)
        workerThread?.cancel()
        workerThread = nil

        let wasEnabled = isEnabled
        isEnabled = false
        isMuted = false
        inputLevel = 0
        outputDbFS = -60.0

        let musicStillUsingMic = MusicStreamManager.shared.isPlaying
            && !MusicStreamManager.shared.isPaused
            && !MusicStreamManager.shared.isMicMuted
            && MusicStreamManager.shared.sourceMode.usesMicrophone

        if !musicStillUsingMic {
            LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: restoreSession)
        }

        let room = VoiceRoomManager.shared
        if wasEnabled && room.isRunning {
            let silence = Data([0xF8, 0xFF, 0xFE])
            for _ in 0..<4 { room.broadcastOpusPacket(silence) }
            room.setSpeaking(false)
            if let prevMute = previousRoomMute {
                room.updateToggles(mute: prevMute, deaf: room.selfDeaf, video: room.selfVideo)
            }
            room.addLog("⏹ Đã TẮT Nói Qua Mic trong Treo Room.")
        }
        previousRoomMute = nil
    }

    private func launchRealtimeWorker(dspConfig: RemoteAudioDspDTO) {
        stopFlag.set(false)

        let stopRef = self.stopFlag
        let paramsRef = self.rtParams
        let sessionBox = VoiceRoomManager.shared.audioSessionsBox
        let sr = Int32(dspConfig.opus_sample_rate ?? 48000)
        let ch = Int32(dspConfig.opus_channels ?? 2)
        let br = Int32(dspConfig.opus_bitrate ?? 256000)

        let thread = Thread { [weak self] in
            Thread.current.name = "QT.TreoLiveMic.20ms"
            Thread.current.qualityOfService = .userInteractive
            Thread.current.threadPriority = 1.0

            guard let encoder = NativeOpusEncoder(sampleRate: sr, channels: ch, bitRate: br) else { return }
            let dsp = RealtimeAudioDSPProcessor(dspConfig: dspConfig)
            var mono = [Float](repeating: 0, count: 960)
            var left = [Float](repeating: 0, count: 960)
            var right = [Float](repeating: 0, count: 960)
            let silenceOpus = Data([0xF8, 0xFF, 0xFE])

            let stepTicks = MachRealtimeClock.nanosToAbs(20_000_000)
            let maxLagTicks = MachRealtimeClock.nanosToAbs(80_000_000)
            var nextDeadline = mach_absolute_time()
            var tickCounter = 0
            var holdoverFrames = 0

            while !Thread.current.isCancelled {
                if stopRef.get() { break }

                // Kiểm tra khóa phiên Lớp 4 định kỳ + tự làm mới permit Cloudflare cho phiên 24/7
                if tickCounter % 150 == 0 {
                    if !SecurityGuard.shared.verifyExecutionPermit() {
                        DispatchQueue.main.async { [weak self] in
                            self?.stopInTreoRoom()
                        }
                        break
                    }
                    if !RemoteFeatureVault.shared.hasValidPermit(for: .liveMic) {
                        Task { _ = await LicenseManager.shared.authorizeFeature(.liveMic) }
                    }
                }

                nextDeadline &+= stepTicks
                let cfg = paramsRef.read()
                let hasVoice = !cfg.isMuted && LiveMicCaptureEngine.shared.popFrame960(into: &mono, noiseGateThreshold: cfg.noiseGate)

                let isCavern = (cfg.reverbStyle == .cavernRoar || cfg.voicePreset == .cavernRoar)
                let effEchoTail = max(cfg.echoAmt, isCavern ? 1.75 : (cfg.voicePreset == .echoKaraoke ? 0.95 : (cfg.voicePreset == .demon ? 0.55 : 0.0)))
                if hasVoice {
                    // Giữ mở kênh đủ lâu (tới 5.5 giây ở chế độ Vang Hút Hang Động) để đuôi vang gầm ngân trọn vẹn!
                    holdoverFrames = isCavern
                        ? max(80, Int(95.0 + min(2.5, effEchoTail) * 72.0))
                        : max(20, Int(22.0 + min(2.5, effEchoTail) * 58.0))
                } else if holdoverFrames > 0 {
                    holdoverFrames -= 1
                }

                let activeSessions = sessionBox.get()
                if activeSessions.isEmpty {
                    // Phòng Treo Room đã dừng -> tự tắt hoàn toàn Live Mic & giải phóng phần cứng!
                    DispatchQueue.main.async { [weak self] in
                        self?.stopInTreoRoom()
                    }
                    break
                }

                var peak: Float = 0
                var frameDbFS: Float = -60.0
                if hasVoice || holdoverFrames > 0 {
                    if hasVoice {
                        _ = dsp.applyLiveMicConditioner(
                            mono: &mono,
                            micGainDb: cfg.micGainDb,
                            voiceBass: cfg.bass,
                            leftOut: &left,
                            rightOut: &right
                        )
                    } else {
                        // Đang ngân đuôi vang sau khi dứt câu: ngắt nhiễu phòng đầu vào để chỉ còn tiếng ngân Đại Sảnh mượt sạch!
                        for i in 0..<960 { left[i] = 0; right[i] = 0 }
                    }
                    if cfg.voicePreset != .normal || abs(cfg.pitchSemis) > 0.08 || effEchoTail > 0.01 {
                        dsp.applyVoiceChanger(
                            left: &left,
                            right: &right,
                            preset: cfg.voicePreset,
                            pitchOffsetSemitones: cfg.pitchSemis,
                            echoAmount: cfg.echoAmt,
                            reverbStyle: cfg.reverbStyle
                        )
                    }
                    let masterRes = dsp.applyMasterLoudnessAndStereoPan(
                        left: &left,
                        right: &right,
                        volume: 1.0,
                        boostDb: cfg.boostDb,
                        bassAmount: cfg.bass,
                        vocalClarity: cfg.vocalClarity,
                        isCleanMode: false,
                        isMaxMode: cfg.isMaxMode,
                        audioFX: .normal,
                        earMode: cfg.earMode,
                        manualPan: cfg.manualPan
                    )
                    peak = masterRes.level
                    frameDbFS = masterRes.outputDbFS
                    if let opus = encoder.encode(leftChannel: left, rightChannel: right) {
                        for s in activeSessions where s.isVoiceUDPReady {
                            s.sendOpusPacket(opus)
                        }
                    }
                } else {
                    for s in activeSessions where s.isVoiceUDPReady {
                        s.sendOpusPacket(silenceOpus)
                    }
                }

                tickCounter += 1
                if tickCounter % 5 == 0 {
                    let levelToReport = peak
                    let dbToReport = frameDbFS
                    DispatchQueue.main.async { [weak self] in
                        self?.inputLevel = levelToReport
                        self?.outputDbFS = dbToReport
                    }
                }

                let now = mach_absolute_time()
                if nextDeadline > now {
                    mach_wait_until(nextDeadline)
                } else if now - nextDeadline > maxLagTicks {
                    nextDeadline = now
                }
            }
        }
        self.workerThread = thread
        thread.start()
    }
}

struct ParallelLiveMicDeckCard: View {
    @ObservedObject var liveMic = TreoRoomLiveMicManager.shared
    @ObservedObject var voiceRoom = VoiceRoomManager.shared
    @State private var expanded = false

    private let accent = Color(red: 0.96, green: 0.26, blue: 0.36)

    var body: some View {
        let micOpen = liveMic.isEnabled && !liveMic.isMuted && voiceRoom.isRunning
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            micOpen
                                ? LinearGradient(colors: [.red, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                                : LinearGradient(colors: [Color.gray.opacity(0.35), Color.gray.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 38, height: 38)
                    Image(systemName: micOpen ? "mic.and.signal.meter.fill" : "mic.slash.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(micOpen ? .white : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Nói Qua Mic (Xả Mic Trực Tiếp)")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Text(micOpen ? "● ĐANG BẬT" : "ĐÃ TẮT")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(micOpen ? accent : Color.secondary.opacity(0.14))
                            .foregroundColor(micOpen ? .white : .secondary)
                            .clipShape(Capsule())
                    }
                    Text("Nói vào iPhone -> cả dàn Token phát to + đổi giọng + trái/phải")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { liveMic.isEnabled && voiceRoom.isRunning },
                    set: { liveMic.setLiveMicEnabled($0) }
                ))
                .labelsHidden()
                .tint(accent)
            }
            .onChange(of: voiceRoom.isRunning) { running in
                if !running && (liveMic.isEnabled || LiveMicCaptureEngine.shared.isCapturing) {
                    liveMic.stopInTreoRoom()
                }
            }

            if let err = liveMic.errorMessage {
                Text("⚠️ \(err)")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
            }

            HStack(spacing: 8) {
                GeometryReader { geo in
                    let safeW = geo.size.width.isFinite ? max(0, geo.size.width) : 0
                    let safeLvl = liveMic.inputLevel.isFinite ? min(1.0, max(0.0, CGFloat(liveMic.inputLevel))) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(UIColor.tertiarySystemGroupedBackground))
                        Capsule()
                            .fill(LinearGradient(colors: [.green, .orange, .red], startPoint: .leading, endPoint: .trailing))
                            .frame(width: min(safeW, max(min(6, safeW), safeW * safeLvl)))
                    }
                }
                .frame(height: 10)

                Text(micOpen && liveMic.outputDbFS.isFinite && liveMic.outputDbFS > -58.0
                     ? String(format: "%.1f dBFS", liveMic.outputDbFS)
                     : AudioDecibels.formatGainDb(liveMic.micGainDb + liveMic.boostDb))
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundColor(micOpen ? .green : accent)
                    .fixedSize()

                if liveMic.isEnabled {
                    Button {
                        liveMic.isMuted.toggle()
                    } label: {
                        Text(liveMic.isMuted ? "Mở Mic" : "Tạm Ngắt")
                            .font(.caption2.bold())
                            .foregroundColor(liveMic.isMuted ? .green : .orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background((liveMic.isMuted ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Text(expanded ? "Thu gọn" : "Chỉnh Giọng & Độ To")
                        .font(.caption2.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    // Chọn Giọng
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(VoiceChangerPreset.allCases) { vp in
                                let sel = (liveMic.voicePreset == vp)
                                Button {
                                    liveMic.voicePreset = vp
                                    if vp == .cavernRoar {
                                        liveMic.reverbStyle = .cavernRoar
                                        if liveMic.echoAmount < 1.5 { liveMic.echoAmount = 1.75 }
                                    } else if vp == .echoKaraoke {
                                        liveMic.reverbStyle = .studioHall
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: vp.icon).font(.system(size: 10, weight: .bold))
                                        Text(vp.rawValue).font(.system(size: 11, weight: .bold, design: .rounded))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(sel ? accent : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                    .foregroundColor(sel ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Chọn Tai Trái / Giữa / Phải / 8D
                    HStack(spacing: 6) {
                        ForEach([StereoEarMode.left, .center, .right, .auto8D]) { em in
                            let sel = (liveMic.earMode == em)
                            Button {
                                liveMic.earMode = em
                            } label: {
                                Text(em == .left ? "◀ Trái" : (em == .right ? "Phải ▶" : (em == .center ? "● Giữa" : "🎧 8D")))
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(sel ? Color.indigo : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                    .foregroundColor(sel ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Chỉnh Độ Trầm Ấm, Tông Giọng & Độ Vang Đại Sảnh (Hall Reverb + Echo 0%...200%)
                    voiceToneBassReverbSection

                    // Chỉnh Độ To Thu Mic & Xả Phòng chuẩn đơn vị Decibel (-6 dB ... +1000 dB MAX!)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Độ nhạy thu Mic (Pre-Amp): \(AudioDecibels.formatGainDbWithPercent(liveMic.micGainDb))")
                                .font(.caption.bold())
                                .foregroundColor(.green)
                                .lineLimit(1)
                            Spacer()
                        }
                        StudioSmoothSlider(value: $liveMic.micGainDb, range: -6.0...1000.0, step: 1.0, tint: .green)
                        HStack(spacing: 5) {
                            ForEach([Float(0), Float(50), Float(200), Float(500), Float(1000)], id: \.self) { db in
                                let sel = abs(liveMic.micGainDb - db) < 1.5
                                Button {
                                    liveMic.micGainDb = db
                                } label: {
                                    Text(db == 0 ? "0 dB" : (db == 1000 ? "+1000 dB" : "+\(Int(db)) dB"))
                                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(sel ? Color.green : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                        .foregroundColor(sel ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Công suất Xả Mic: \(AudioDecibels.formatGainDb(liveMic.boostDb)) (Tổng \(AudioDecibels.formatGainDb(liveMic.micGainDb + liveMic.boostDb)))")
                                .font(.caption.bold())
                                .foregroundColor(accent)
                                .lineLimit(1)
                            Spacer()
                            Toggle("MAX V9", isOn: $liveMic.isMaxMode)
                                .font(.caption2.bold())
                                .fixedSize()
                                .tint(.red)
                        }
                        StudioSmoothSlider(value: $liveMic.boostDb, range: 0.0...1000.0, step: 1.0, tint: accent)

                        HStack(spacing: 5) {
                            ForEach([Float(0), Float(60), Float(250), Float(500), Float(1000)], id: \.self) { b in
                                let sel = abs(liveMic.boostDb - b) < 2.6
                                Button {
                                    liveMic.boostDb = b
                                } label: {
                                    Text(b == 0 ? "0 dB" : (b == 1000 ? "+1000 dB" : "+\(Int(b)) dB"))
                                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(sel ? accent : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                        .foregroundColor(sel ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack {
                            Text("Độ rõ lời & sáng giọng: \(Int((liveMic.vocalClarity.isFinite ? liveMic.vocalClarity : 1.0) * 100))%")
                                .font(.caption2.bold())
                                .foregroundColor(.cyan)
                            Spacer()
                        }
                        StudioSmoothSlider(value: $liveMic.vocalClarity, range: 0.5...2.4, step: 0.05, tint: .cyan)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(liveMic.isEnabled ? accent.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: liveMic.isEnabled ? 1.5 : 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 10, y: 4)
    }

    private var voiceToneBassReverbSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Kiểu Vang & Độ Vang: \(Int((liveMic.echoAmount.isFinite ? liveMic.echoAmount : 0) * 100))%")
                    .font(.caption.bold())
                    .foregroundColor(liveMic.reverbStyle == .cavernRoar ? .orange : .indigo)
                Spacer()
                if liveMic.echoAmount != 0 || liveMic.pitchSemitones != 0 || liveMic.bassAmount != 45 || liveMic.reverbStyle != .studioHall {
                    Button("Mặc định") {
                        liveMic.echoAmount = 0.35
                        liveMic.reverbStyle = .studioHall
                        liveMic.pitchSemitones = 0
                        liveMic.bassAmount = 45
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.purple)
                }
            }

            HStack(spacing: 6) {
                ForEach(ReverbStyle.allCases) { rs in
                    let sel = (liveMic.reverbStyle == rs)
                    Button {
                        liveMic.reverbStyle = rs
                        if rs == .cavernRoar && liveMic.echoAmount < 1.2 {
                            liveMic.echoAmount = 1.75
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: rs.icon).font(.system(size: 10, weight: .bold))
                            Text(rs.rawValue).font(.system(size: 11, weight: .heavy, design: .rounded))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(sel ? (rs == .cavernRoar ? Color.orange : Color.indigo) : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                        .foregroundColor(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            StudioSmoothSlider(value: $liveMic.echoAmount, range: 0.0...2.5, step: 0.05, tint: liveMic.reverbStyle == .cavernRoar ? .orange : .indigo)
            HStack(spacing: 5) {
                ForEach([Float(0.0), Float(0.6), Float(1.2), Float(1.8), Float(2.5)], id: \.self) { ev in
                    let sel = abs(liveMic.echoAmount - ev) < 0.05
                    Button {
                        liveMic.echoAmount = ev
                    } label: {
                        Text(ev == 0 ? "0% Khô" : (ev == 2.5 ? "250% Siêu Hút" : "\(Int(ev * 100))%"))
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(sel ? (liveMic.reverbStyle == .cavernRoar ? Color.orange : Color.indigo) : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Độ Trầm Ấm Giọng (Bass): +\(Int(liveMic.bassAmount.isFinite ? liveMic.bassAmount : 0))")
                        .font(.caption.bold())
                        .foregroundColor(.purple)
                    Spacer()
                }
                StudioSmoothSlider(value: $liveMic.bassAmount, range: 0.0...200.0, step: 5.0, tint: .purple)
                HStack(spacing: 5) {
                    ForEach([Float(0), Float(50), Float(100), Float(150), Float(200)], id: \.self) { bv in
                        let sel = abs(liveMic.bassAmount - bv) < 4.0
                        Button {
                            liveMic.bassAmount = bv
                        } label: {
                            Text(bv == 0 ? "Gốc" : (bv == 200 ? "+200 Siêu Trầm" : "+\(Int(bv))"))
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(sel ? Color.purple : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    let safePitch = liveMic.pitchSemitones.isFinite ? liveMic.pitchSemitones : 0
                    Text("Tông Giọng Trầm / Thanh (Pitch): \(safePitch == 0 ? "0 Gốc" : String(format: "%+.1f", safePitch))")
                        .font(.caption.bold())
                        .foregroundColor(.pink)
                    Spacer()
                }
                StudioSmoothSlider(value: $liveMic.pitchSemitones, range: -12.0...12.0, step: 0.5, tint: .pink)
                HStack(spacing: 5) {
                    ForEach([Float(-6.0), Float(-3.0), Float(0.0), Float(4.0), Float(8.0)], id: \.self) { pv in
                        let sel = abs(liveMic.pitchSemitones - pv) < 0.25
                        Button {
                            liveMic.pitchSemitones = pv
                        } label: {
                            Text(pv == 0 ? "0 Gốc" : (pv < 0 ? "\(Int(pv)) Trầm" : "+\(Int(pv)) Thanh"))
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(sel ? Color.pink : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(11)
        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}
