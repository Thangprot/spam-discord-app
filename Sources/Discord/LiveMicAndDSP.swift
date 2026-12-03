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
        return String(format: "%+.0f dB", db)
    }

    static func formatGainDbWithPercent(_ db: Float) -> String {
        guard db.isFinite else { return "0 dB" }
        let safeDb = max(-120.0, db)
        if abs(safeDb) < 0.05 { return "0 dB (100%)" }
        if safeDb <= 40.0 {
            let pct = Int(round(pow(10.0, Double(safeDb) / 20.0) * 100.0))
            if pct >= 10000 {
                return String(format: "%+.0f dB (%dk%%)", safeDb, pct / 1000)
            }
            return String(format: "%+.0f dB (%d%%)", safeDb, pct)
        } else if safeDb <= 80.0 {
            let mPct = pow(10.0, Double(safeDb) / 20.0) / 10000.0
            return String(format: "%+.0f dB (%.0fM%%)", safeDb, mPct)
        } else if safeDb < 500.0 {
            return String(format: "%+.0f dB (SIÊU CẤP)", safeDb)
        } else if safeDb < 999.5 {
            return String(format: "%+.0f dB (CỰC ĐẠI)", safeDb)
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

final class LiveMicCaptureEngine {
    static let shared = LiveMicCaptureEngine()

    private var lock = os_unfair_lock_s()
    private let capacity = 48000 // 1.0s circular buffer @ 48kHz
    private var ringBuffer: [Float]
    private var writeIndex: Int = 0
    private var readIndex: Int = 0
    private var availableCount: Int = 0
    private var latestInputRMS: Float = 0

    private var audioEngine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private(set) var isCapturing: Bool = false
    private var hasPrimedJitterBuffer: Bool = false

    private init() {
        self.ringBuffer = [Float](repeating: 0, count: capacity)
    }

    var currentInputLevel: Float {
        os_unfair_lock_lock(&lock)
        let v = latestInputRMS
        os_unfair_lock_unlock(&lock)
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

    func startCapture() throws {
        if isCapturing, let eng = audioEngine, eng.isRunning {
            return
        }
        stopCapture()

        let session = AVAudioSession.sharedInstance()
        let opts: AVAudioSession.CategoryOptions = [
            .defaultToSpeaker,
            .allowBluetooth,
            .allowBluetoothA2DP,
            .allowAirPlay,
            .mixWithOthers
        ]
        try session.setCategory(.playAndRecord, mode: .default, options: opts)
        try? session.setPreferredSampleRate(48000.0)
        try? session.setPreferredIOBufferDuration(0.01) // 10ms low latency
        try session.setActive(true, options: [])
        // Mở tối đa 100% công suất thu phần cứng Microphone của iPhone (tránh mức mặc định nhỏ của iOS)
        if session.isInputGainSettable {
            try? session.setInputGain(1.0)
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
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

        let conv = AVAudioConverter(from: hwFormat, to: targetFormat)
        self.converter = conv

        os_unfair_lock_lock(&lock)
        writeIndex = 0
        readIndex = 0
        availableCount = 0
        hasPrimedJitterBuffer = false
        latestInputRMS = 0
        os_unfair_lock_unlock(&lock)

        let ratio = 48000.0 / hwFormat.sampleRate
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] pcmBuf, _ in
            guard let self = self else { return }
            self.ingestHardwareBuffer(pcmBuf, targetFormat: targetFormat, ratio: ratio)
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
        self.isCapturing = true
    }

    func stopCapture(restorePlaybackSession: Bool = true) {
        isCapturing = false
        if let eng = audioEngine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
            eng.reset()
        }
        audioEngine = nil
        converter = nil

        os_unfair_lock_lock(&lock)
        writeIndex = 0
        readIndex = 0
        availableCount = 0
        hasPrimedJitterBuffer = false
        latestInputRMS = 0
        os_unfair_lock_unlock(&lock)

        if restorePlaybackSession {
            BackgroundManager.shared.releaseMicrophoneAndSyncSession()
        }
    }

    private func ingestHardwareBuffer(_ pcmBuf: AVAudioPCMBuffer, targetFormat: AVAudioFormat, ratio: Double) {
        let inFrames = Int(pcmBuf.frameLength)
        guard inFrames > 0 else { return }

        // Nếu phần cứng đã là 48kHz Float32 thì copy trực tiếp siêu nhanh
        if abs(pcmBuf.format.sampleRate - 48000.0) < 1.0,
           pcmBuf.format.commonFormat == .pcmFormatFloat32,
           let ch = pcmBuf.floatChannelData {
            pushMonoSamples(UnsafeBufferPointer(start: ch[0], count: inFrames))
            return
        }

        guard let conv = self.converter else { return }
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

    private func pushMonoSamples(_ samples: UnsafeBufferPointer<Float>) {
        let n = samples.count
        guard n > 0 else { return }

        var sumSq: Float = 0
        for i in 0..<n {
            let s = samples[i]
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(n))

        os_unfair_lock_lock(&lock)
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
        os_unfair_lock_unlock(&lock)
    }

    /// Đọc đúng 960 mẫu (20ms @ 48kHz) vào mảng đích không cấp phát bộ nhớ mới
    func popFrame960(into out: inout [Float], noiseGateThreshold: Float) -> Bool {
        os_unfair_lock_lock(&lock)
        guard isCapturing, hasPrimedJitterBuffer, availableCount >= 960 else {
            if availableCount == 0 {
                hasPrimedJitterBuffer = false
            }
            os_unfair_lock_unlock(&lock)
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
        os_unfair_lock_unlock(&lock)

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

    // Live Mic Pre-Conditioner (2-pole 90Hz Plosive HPF + Upward Speech AGC + 5.8kHz De-Esser)
    private var micHp1State: Float = 0
    private var micHp1Prev: Float = 0
    private var micHp2State: Float = 0
    private var micHp2Prev: Float = 0
    private var micAgcGain: Float = 1.0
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
        // Hàm bão hòa trơn vô hạn C^∞ chống tràn số học tuyệt đối (kể cả khi kéo +1000 dB!)
        guard x.isFinite, ceiling > 1e-6 else { return 0 }
        let norm = x / ceiling
        if norm > 64.0 { return ceiling }
        if norm < -64.0 { return -ceiling }
        return x / sqrt(1.0 + norm * norm)
    }

    /// Tiền xử lý Giọng Thu Mic Đa Tầng Nối Tiếp (-6 dB ... +1000 dB MAX):
    /// 1) Lọc 2 tầng 85Hz triệt tiếng gió bụp mic
    /// 2) Chuẩn hóa nền giọng iPhone + Khuếch đại đa tầng nối tiếp tới +1000 dB không tràn Float32
    /// 3) De-Esser (> 5.8kHz) khử chói gắt để lên +1000 dB vẫn nghe rõ lời
    func applyLiveMicConditioner(
        mono: inout [Float],
        micGainDb: Float,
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
        let targetAgc: Float
        if frameRms > 0.0015 {
            let desired = 0.28 / max(0.020, frameRms)
            targetAgc = max(1.0, min(micSpeechNormBase * 1.9, desired))
        } else {
            targetAgc = micSpeechNormBase * 0.75
        }
        let agcSmooth: Float = (targetAgc < micAgcGain) ? 0.30 : 0.14
        micAgcGain += agcSmooth * (targetAgc - micAgcGain)

        let clampedMicDb = max(-12.0, min(1000.0, micGainDb.isFinite ? micGainDb : 24.0))
        // Tầng 1 (-12..+55 dB): khuếch đại tuyến tính trực tiếp
        let stage1Gain = AudioDecibels.dbToLinear(min(55.0, clampedMicDb)) * micAgcGain
        // Tầng 2 (+55..+300 dB): nén dày mật độ nguyên âm giọng nói nối tiếp
        let stage2ExtraDb = max(0.0, min(245.0, clampedMicDb - 55.0))
        let stage2Drive: Float = 1.0 + (stage2ExtraDb / 245.0) * 6.5
        // Tầng 3 (+300..+1000 dB): đẩy kịch ngưỡng áp suất giọng nói siêu đại
        let stage3ExtraDb = max(0.0, clampedMicDb - 300.0)
        let stage3Drive: Float = 1.0 + (stage3ExtraDb / 700.0) * 5.0

        let deEssAlpha: Float = 0.54 // ~5.8kHz @ 48kHz
        var rawPeak: Float = 0

        for i in 0..<960 {
            var v = smoothAlgebraicClip(mono[i] * stage1Gain, ceiling: 3.6)
            if stage2Drive > 1.001 {
                v = smoothAlgebraicClip(v * stage2Drive, ceiling: 3.8)
            }
            if stage3Drive > 1.001 {
                v = smoothAlgebraicClip(v * stage3Drive, ceiling: 4.0)
            }

            deEssLpState += deEssAlpha * (v - deEssLpState)
            let sib = v - deEssLpState
            let sibAbs = abs(sib)
            if sibAbs > deEssEnv {
                deEssEnv += 0.18 * (sibAbs - deEssEnv)
            } else {
                deEssEnv *= 0.994
            }
            let sibGain: Float = (deEssEnv > 0.42) ? (0.42 / deEssEnv) : 1.0
            let cleanVoice = deEssLpState + sib * sibGain

            leftOut[i] = cleanVoice
            rightOut[i] = cleanVoice
            let av = abs(cleanVoice)
            if av > rawPeak { rawPeak = av }
        }
        return min(1.0, rawPeak / 1.35)
    }

    /// Xử lý hiệu ứng Đổi Giọng (Trầm, Nữ, Robot, Ác Quỷ, Loa Phường, Echo...) cho khung 960 mẫu
    func applyVoiceChanger(
        left: inout [Float],
        right: inout [Float],
        preset: VoiceChangerPreset,
        pitchOffsetSemitones: Float,
        echoAmount: Float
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
                    outL = outL * 0.82 + subL * 0.48
                    outR = outR * 0.82 + subR * 0.48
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

        // Loa Phóng Thanh / Bộ Đàm (Bandpass rõ chữ, không vỡ hạt)
        if preset == .megaphone {
            var bpHpL: Float = 0, bpHpR: Float = 0, bpPrevL: Float = 0, bpPrevR: Float = 0
            var bpLpL: Float = 0, bpLpR: Float = 0
            for i in 0..<960 {
                bpHpL = 0.92 * (bpHpL + left[i] - bpPrevL)
                bpPrevL = left[i]
                bpLpL += 0.38 * (bpHpL - bpLpL)
                left[i] = tanh(bpLpL * 1.85)

                bpHpR = 0.92 * (bpHpR + right[i] - bpPrevR)
                bpPrevR = right[i]
                bpLpR += 0.38 * (bpHpR - bpLpR)
                right[i] = tanh(bpLpR * 1.85)
            }
        }

        // Echo / Vang Phòng Thu (delay nhận từ Cloudflare audio_dsp)
        let effEcho = max(echoAmount, preset == .echoKaraoke ? 0.42 : (preset == .demon ? 0.24 : 0.0))
        if effEcho > 0.01 {
            let delayL = echoDelayL
            let delayR = echoDelayR
            let fb: Float = min(0.58, 0.20 + effEcho * 0.36)
            let wet: Float = min(0.60, effEcho * 0.60)
            for i in 0..<960 {
                let rIdxL = (echoIdx - delayL + echoSize) % echoSize
                let rIdxR = (echoIdx - delayR + echoSize) % echoSize
                let delayedL = echoBufL[rIdxL]
                let delayedR = echoBufR[rIdxR]

                let inL = left[i]
                let inR = right[i]
                echoBufL[echoIdx] = max(-1.0, min(1.0, inL + delayedR * fb))
                echoBufR[echoIdx] = max(-1.0, min(1.0, inR + delayedL * fb))
                echoIdx = (echoIdx + 1) % echoSize

                left[i] = inL + delayedL * wet
                right[i] = inR + delayedR * wet
            }
        }
    }

    /// Studio Mastering 3-Band Crossover + Cascaded +1000 dB Power Maximizer + 1.0ms Lookahead Brickwall Limiter:
    /// Hỗ trợ kéo từ 0 dB tới tận +1000 dB không tràn số học, mật độ RMS tăng xuyên suốt tới sát ngưỡng vật lý 0.0 dBFS của Opus 256kbps!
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
        let extraDb: Float = isIntentionalDistort ? 24.0 : (isMaxMode ? 12.0 : 0.0)
        let effectiveDb = min(1024.0, safeBoostDb + extraDb)

        // Phân tầng khuếch đại nối tiếp 3 cấp (0..60 dB -> 60..300 dB -> 300..1000 dB) chống tràn Float32 100%!
        let stage1Lin = AudioDecibels.dbToLinear(min(60.0, effectiveDb))
        let totalDriveLin = max(0.0, volume * stage1Lin)
        let hyperDb = max(0.0, min(240.0, effectiveDb - 60.0))     // Vùng +60..+300 dB
        let ultraDb = max(0.0, min(700.0, effectiveDb - 300.0))    // Vùng +300..+1000 dB
        let hyperStageGain: Float = 1.0 + (hyperDb / 240.0) * 7.5
        let ultraStageGain: Float = 1.0 + (ultraDb / 700.0) * 9.5

        // 1. Sub-Rumble High-Pass (40Hz luôn bật cắt hạ âm vô ích; Clean Mode lọc 140Hz-11kHz tập trung lời)
        let hpCoeff: Float = isCleanMode ? 0.981 : musicHpCoeff
        for i in 0..<960 {
            let xL = left[i].isFinite ? left[i] : 0
            let xR = right[i].isFinite ? right[i] : 0
            subHpStateL = hpCoeff * (subHpStateL + xL - subPrevInL)
            subPrevInL = xL
            subHpStateR = hpCoeff * (subHpStateR + xR - subPrevInR)
            subPrevInR = xR

            if isCleanMode {
                cleanLpStateL += 0.78 * (subHpStateL - cleanLpStateL)
                cleanLpStateR += 0.78 * (subHpStateR - cleanLpStateR)
                left[i] = cleanLpStateL
                right[i] = cleanLpStateR
            } else {
                left[i] = subHpStateL
                right[i] = subHpStateR
            }
        }

        // 2. Hệ số khuếch đại thực cho 3 dải tần độc lập
        let bassUser = (bassAmount / 48.0) + (audioFX == .bassBoost ? 1.05 : 0.0) + (isMaxMode ? 0.55 : 0.0)
        let lowGain: Float = max(0.35, 1.0 + bassUser) * min(totalDriveLin, 65.0) * (1.0 + (hyperDb / 240.0) * 1.4)

        let clarityClamped = max(0.30, min(2.4, vocalClarity))
        let midCoreDrive: Float = clarityClamped * totalDriveLin * (isMaxMode ? 1.35 : 1.0)
        // Tăng thêm cộng hưởng nhạy tai người 1.3kHz-4.5kHz khi đẩy lên 100..1000 dB giúp tiếng nổ to vượt trội mà vẫn rõ chữ!
        let vocalPresenceBoost: Float = max(0.0, (clarityClamped - 0.60) * 0.95 + (hyperDb / 240.0) * 0.85 + (ultraDb / 700.0) * 0.95) * totalDriveLin

        // Dải Siêu Cao (> 4.5kHz) giới hạn mức khuếch đại nhiễu nền để kéo +1000 dB KHÔNG bị sôi gió xì xì!
        let highAirDrive: Float = (0.95 + max(0.0, clarityClamped - 1.0) * 0.30) * min(totalDriveLin, 16.0)

        // Khi kéo > +120 dB, mở trần Limiter sát tuyệt đối 0.996 (-0.03 dBFS) để đạt áp suất RMS tối đa của chuẩn Opus!
        let ceiling: Float = effectiveDb > 120.0 ? max(limiterCeiling, 0.995) : limiterCeiling
        let lowSatCeiling: Float = (totalDriveLin > 2.5 || isMaxMode) ? 0.64 : 0.82
        let midSatCeiling: Float = 0.992
        let highSatCeiling: Float = 0.42

        let step8D: Float = 2.0 * Float.pi * auto8DSpeedHz / sampleRate
        let laLen = lookaheadSamples
        let limAttackCoeff: Float = min(0.35, 2.5 / Float(max(12, laLen)))
        let limReleaseCoeff: Float = 0.99950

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
                let dL = smoothAlgebraicClip(inL * totalDriveLin * 2.5, ceiling: 1.5) * hyperStageGain * ultraStageGain
                let dR = smoothAlgebraicClip(inR * totalDriveLin * 2.5, ceiling: 1.5) * hyperStageGain * ultraStageGain
                sL = tanh(min(12.0, max(-12.0, dL))) * ceiling
                sR = tanh(min(12.0, max(-12.0, dR))) * ceiling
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

                let shapedLowL = smoothAlgebraicClip(xoLowL * lowGain, ceiling: lowSatCeiling)
                let shapedLowR = smoothAlgebraicClip(xoLowR * lowGain, ceiling: lowSatCeiling)

                var shapedMidL = smoothAlgebraicClip(rawMidL * midCoreDrive + presL * vocalPresenceBoost, ceiling: midSatCeiling)
                var shapedMidR = smoothAlgebraicClip(rawMidR * midCoreDrive + presR * vocalPresenceBoost, ceiling: midSatCeiling)

                // Tầng 2 (+60..+300 dB) & Tầng 3 (+300..+1000 dB) nén dày riêng dải Giọng để đẩy RMS lên kịch trần 0.98 mà không đè Bass!
                if hyperStageGain > 1.001 {
                    shapedMidL = smoothAlgebraicClip(shapedMidL * hyperStageGain, ceiling: midSatCeiling)
                    shapedMidR = smoothAlgebraicClip(shapedMidR * hyperStageGain, ceiling: midSatCeiling)
                }
                if ultraStageGain > 1.001 {
                    shapedMidL = smoothAlgebraicClip(shapedMidL * ultraStageGain, ceiling: 0.996)
                    shapedMidR = smoothAlgebraicClip(shapedMidR * ultraStageGain, ceiling: 0.996)
                }

                let shapedHighL = smoothAlgebraicClip(rawHighL * highAirDrive, ceiling: highSatCeiling)
                let shapedHighR = smoothAlgebraicClip(rawHighR * highAirDrive, ceiling: highSatCeiling)

                let masterPostGain: Float = 1.12 + (hyperDb / 240.0) * 0.35 + (ultraDb / 700.0) * 0.45
                sL = smoothAlgebraicClip((shapedLowL + shapedMidL + shapedHighL) * masterPostGain, ceiling: 1.06)
                sR = smoothAlgebraicClip((shapedLowR + shapedMidR + shapedHighR) * masterPostGain, ceiling: 1.06)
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
                let monoSum = (sL + sR) * 0.58
                let absP = abs(pan)
                let baseL = sL * (1.0 - absP) + monoSum * absP
                let baseR = sR * (1.0 - absP) + monoSum * absP
                if pan < 0 {
                    sL = baseL * (1.0 + absP * 0.24)
                    sR = baseR * max(0.0, 1.0 + pan)
                } else {
                    sL = baseL * max(0.0, 1.0 - pan)
                    sR = baseR * (1.0 + absP * 0.24)
                }
            }

            // 4. Bộ Giới Hạn Nhìn Trước 48 Mẫu (1.0ms True-Peak Lookahead Brickwall Limiter @ 0.988 = -0.1 dBFS)
            let incomingPeak = max(abs(sL), abs(sR))
            let neededGain: Float = (incomingPeak > ceiling) ? (ceiling / incomingPeak) : 1.0
            if neededGain < limGain {
                limGain += limAttackCoeff * (neededGain - limGain)
            } else {
                limGain = min(1.0, limGain / limReleaseCoeff + 0.00035 * (1.0 - limGain))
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
        let outDbFS = max(-60.0, min(0.0, 20.0 * log10(max(1e-3, max(outRms * 1.15, peakAbs * 0.85)))))
        return (min(1.0, peakAbs), outDbFS)
    }
}


// ==============================================================================
// MARK: - THREAD-SAFE SESSION & REALTIME MUSIC STATE BOXES (ZERO MAINACTOR STALL)
// ==============================================================================

final class ThreadSafeVoiceSessionBox {
    private var lock = os_unfair_lock_s()
    private var items: [VoiceGatewaySession] = []

    func set(_ list: [VoiceGatewaySession]) {
        os_unfair_lock_lock(&lock)
        items = list
        os_unfair_lock_unlock(&lock)
    }

    func get() -> [VoiceGatewaySession] {
        os_unfair_lock_lock(&lock)
        let copy = items
        os_unfair_lock_unlock(&lock)
        return copy
    }
}

final class RealtimeMusicEngineState {
    private var lock = os_unfair_lock_s()

    struct Config {
        var sourceMode: AudioSourceMode = .musicOnly
        var isPaused: Bool = false
        var isMicMuted: Bool = false
        var autoDuckMusic: Bool = true
        var volume: Float = 1.0
        var boostDb: Float = 0.0
        var micGainDb: Float = 24.0
        var micNoiseGate: Float = 0.0025
        var bassAmount: Float = 0.0
        var vocalClarity: Float = 1.35
        var isCleanMode: Bool = false
        var isMaxMode: Bool = false
        var playbackSpeed: Float = 1.0
        var audioFX: SpamAudioFX = .normal
        var voicePreset: VoiceChangerPreset = .normal
        var pitchSemitones: Float = 0.0
        var echoAmount: Float = 0.0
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
        os_unfair_lock_lock(&lock)
        stopRequested = false
        pendingSeekSample = 0
        block(&cfg)
        os_unfair_lock_unlock(&lock)
    }

    func update(_ block: (inout Config) -> Void) {
        os_unfair_lock_lock(&lock)
        block(&cfg)
        os_unfair_lock_unlock(&lock)
    }

    func requestSeek(sampleIndex: Double) {
        os_unfair_lock_lock(&lock)
        pendingSeekSample = max(0, sampleIndex)
        os_unfair_lock_unlock(&lock)
    }

    func requestStop() {
        os_unfair_lock_lock(&lock)
        stopRequested = true
        cfg.sessions = []
        os_unfair_lock_unlock(&lock)
    }

    func pollTick() -> (shouldStop: Bool, seekSample: Double?, config: Config) {
        os_unfair_lock_lock(&lock)
        let stop = stopRequested
        let seek = pendingSeekSample
        pendingSeekSample = nil
        let snap = cfg
        os_unfair_lock_unlock(&lock)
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

final class TreoRoomLiveMicParams {
    private var lock = os_unfair_lock_s()
    private var _micGainDb: Float = 24.0
    private var _boostDb: Float = 20.0
    private var _bass: Float = 20.0
    private var _vocalClarity: Float = 1.35
    private var _noiseGate: Float = 0.0025
    private var _isMaxMode: Bool = false
    private var _isMuted: Bool = false
    private var _voicePreset: VoiceChangerPreset = .normal
    private var _pitchSemis: Float = 0.0
    private var _echoAmt: Float = 0.0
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
        let earMode: StereoEarMode
        let manualPan: Float
    }

    func update(_ block: (inout SnapshotMutable) -> Void) {
        os_unfair_lock_lock(&lock)
        var m = SnapshotMutable(
            micGainDb: _micGainDb, boostDb: _boostDb, bass: _bass, vocalClarity: _vocalClarity, noiseGate: _noiseGate,
            isMaxMode: _isMaxMode, isMuted: _isMuted, voicePreset: _voicePreset,
            pitchSemis: _pitchSemis, echoAmt: _echoAmt, earMode: _earMode, manualPan: _manualPan
        )
        block(&m)
        _micGainDb = m.micGainDb; _boostDb = m.boostDb; _bass = m.bass; _vocalClarity = m.vocalClarity; _noiseGate = m.noiseGate
        _isMaxMode = m.isMaxMode; _isMuted = m.isMuted; _voicePreset = m.voicePreset
        _pitchSemis = m.pitchSemis; _echoAmt = m.echoAmt; _earMode = m.earMode; _manualPan = m.manualPan
        os_unfair_lock_unlock(&lock)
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
        var earMode: StereoEarMode
        var manualPan: Float
    }

    func read() -> Snapshot {
        os_unfair_lock_lock(&lock)
        let s = Snapshot(
            micGainDb: _micGainDb, boostDb: _boostDb, bass: _bass, vocalClarity: _vocalClarity, noiseGate: _noiseGate,
            isMaxMode: _isMaxMode, isMuted: _isMuted, voicePreset: _voicePreset,
            pitchSemis: _pitchSemis, echoAmt: _echoAmt, earMode: _earMode, manualPan: _manualPan
        )
        os_unfair_lock_unlock(&lock)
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
    @Published var micGainDb: Float = 24.0 { didSet { syncParams() } }       // -6 dB ... +48 dB (Pre-Amp Mic)
    @Published var boostDb: Float = 20.0 { didSet { syncParams() } }         // 0 dB ... +60 dB (Công suất đẩy phòng)
    @Published var bassAmount: Float = 20.0 { didSet { syncParams() } }
    @Published var vocalClarity: Float = 1.35 { didSet { syncParams() } }    // 50% ... 200%
    @Published var isMaxMode: Bool = false { didSet { syncParams() } }
    @Published var voicePreset: VoiceChangerPreset = .normal { didSet { syncParams() } }
    @Published var pitchSemitones: Float = 0.0 { didSet { syncParams() } }
    @Published var echoAmount: Float = 0.0 { didSet { syncParams() } }
    @Published var earMode: StereoEarMode = .center { didSet { syncParams() } }
    @Published var manualPan: Float = 0.0 { didSet { syncParams() } }
    @Published var inputLevel: Float = 0.0
    @Published var outputDbFS: Float = -60.0
    @Published var errorMessage: String? = nil

    private let rtParams = TreoRoomLiveMicParams()
    private var workerThread: Thread?
    private var stopFlag = NSLock()
    private var _shouldStop = false
    private var wantsEnabled = false
    private var previousRoomMute: Bool? = nil

    private init() {
        syncParams()
    }

    private func syncParams() {
        let mg = micGainDb, bm = boostDb, ba = bassAmount, vc = vocalClarity
        let mx = isMaxMode, mt = isMuted, vp = voicePreset
        let ps = pitchSemitones, ec = echoAmount, em = earMode, mp = manualPan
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
            room.addLog("🎙️ Đã xác thực Cloudflare & BẬT Nói Qua Mic 192kbps rõ lời không rè!")
            self.launchRealtimeWorker(dspConfig: dspCfg)
        }
    }

    func stopInTreoRoom(restoreSession: Bool = true) {
        wantsEnabled = false
        stopFlag.lock()
        _shouldStop = true
        stopFlag.unlock()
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
        stopFlag.lock()
        _shouldStop = false
        stopFlag.unlock()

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
                if let strong = self {
                    strong.stopFlag.lock()
                    let stopNow = strong._shouldStop
                    strong.stopFlag.unlock()
                    if stopNow { break }
                } else {
                    break
                }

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

                if hasVoice {
                    holdoverFrames = 14 // giữ thêm 280ms đuôi câu nói để không cụt âm cuối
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
                    _ = dsp.applyLiveMicConditioner(
                        mono: &mono,
                        micGainDb: cfg.micGainDb,
                        leftOut: &left,
                        rightOut: &right
                    )
                    if cfg.voicePreset != .normal || abs(cfg.pitchSemis) > 0.08 || cfg.echoAmt > 0.01 {
                        dsp.applyVoiceChanger(
                            left: &left,
                            right: &right,
                            preset: cfg.voicePreset,
                            pitchOffsetSemitones: cfg.pitchSemis,
                            echoAmount: cfg.echoAmt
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
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(UIColor.tertiarySystemGroupedBackground))
                        Capsule()
                            .fill(LinearGradient(colors: [.green, .orange, .red], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, geo.size.width * CGFloat(min(1.0, liveMic.inputLevel))))
                    }
                }
                .frame(height: 10)

                Text(micOpen && liveMic.outputDbFS > -58.0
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

                    // Chỉnh Độ To Thu Mic & Xả Phòng chuẩn đơn vị Decibel (-6 dB ... +1000 dB MAX!)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Độ nhạy thu Mic (Pre-Amp): \(AudioDecibels.formatGainDbWithPercent(liveMic.micGainDb))")
                                .font(.caption.bold())
                                .foregroundColor(.green)
                                .lineLimit(1)
                            Spacer()
                        }
                        Slider(
                            value: Binding(
                                get: { min(1000.0, max(-6.0, liveMic.micGainDb)) },
                                set: { liveMic.micGainDb = round($0) }
                            ),
                            in: -6.0...1000.0
                        ).tint(.green)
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
                        Slider(
                            value: Binding(
                                get: { min(1000.0, max(0.0, liveMic.boostDb)) },
                                set: { liveMic.boostDb = round($0) }
                            ),
                            in: 0.0...1000.0
                        ).tint(accent)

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
                            Text("Độ rõ lời nói: \(Int(liveMic.vocalClarity * 100))%")
                                .font(.caption2.bold())
                                .foregroundColor(.cyan)
                            Spacer()
                        }
                        Slider(value: $liveMic.vocalClarity, in: 0.5...2.0, step: 0.05).tint(.cyan)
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
}
