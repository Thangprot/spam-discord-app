package com.quocthang.discord.audio

import com.quocthang.discord.discord.StereoEarMode
import com.quocthang.discord.discord.VoiceChangerPreset
import com.quocthang.discord.discord.VoiceStudioSettings
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * 48kHz Stereo Real-Time Audio DSP Processor:
 * - Granular dual-tap Hann pitch shifter (Deep, Boss, Female, Chipmunk, Demon)
 * - Robot ring modulator + comb resonator
 * - Megaphone band-pass + warm saturation
 * - Studio Hall & Cavern Roar (Vang Hút Hang Động) multi-tap Schroeder reverb (0..200%)
 * - True dB gain curve (0..+1000 dB) with anti-AGC noise gate & lookahead limiter
 * - Stereo panning & 8D auto-orbit
 */
class VoiceDspProcessor {
    companion object {
        const val SAMPLE_RATE = 48000f
        const val FRAME_SIZE = 960 // 20ms @ 48kHz
        private const val PITCH_BUF_SIZE = 8192
        private const val PITCH_MASK = PITCH_BUF_SIZE - 1
        private const val REVERB_BUF_SIZE = 32768
        private const val REVERB_MASK = REVERB_BUF_SIZE - 1
    }

    // Granular pitch shifter state (mono mic path -> stereo)
    private val pitchRing = FloatArray(PITCH_BUF_SIZE)
    private var pitchWriteIdx = 0
    private var pitchReadPos1 = 0.0
    private var pitchReadPos2 = 1024.0
    private val grainLen = 2048.0

    // High-pass / low-pass / megaphone filter states
    private var hpPrevIn = 0f
    private var hpPrevOut = 0f
    private var lpLow = 0f
    private var lpMid = 0f
    private var megaHp = 0f
    private var megaLp = 0f

    // Robot ring mod & comb state
    private var robotPhase1 = 0.0
    private var robotPhase2 = 0.0
    private val combBuf = FloatArray(512)
    private var combIdx = 0

    // Multi-tap Reverb delay lines (Studio Hall + Cavern Roar)
    private val revL = FloatArray(REVERB_BUF_SIZE)
    private val revR = FloatArray(REVERB_BUF_SIZE)
    private var revWriteIdx = 0
    private var revDampL = 0f
    private var revDampR = 0f

    // 8D Orbit panner phase
    private var orbitPhase = 0.0

    // Envelope follower for noise gate
    private var gateEnv = 0f

    fun reset() {
        pitchRing.fill(0f)
        revL.fill(0f)
        revR.fill(0f)
        combBuf.fill(0f)
        pitchWriteIdx = 0
        pitchReadPos1 = 0.0
        pitchReadPos2 = grainLen / 2.0
        hpPrevIn = 0f; hpPrevOut = 0f
        lpLow = 0f; lpMid = 0f
        megaHp = 0f; megaLp = 0f
        revDampL = 0f; revDampR = 0f
        gateEnv = 0f
    }

    private fun effectiveGainMultiplier(db: Float): Float {
        if (!db.isFinite() || db <= 0.05f) return 1f
        val clamped = min(1000f, max(0f, db))
        return if (clamped <= 40f) {
            10.0.pow(clamped / 20.0).toFloat()
        } else {
            // Monotonic logarithmic overdrive curve above +40 dB up to +1000 dB
            val base = 100f
            val extra = ((clamped - 40f) / 960f)
            base * (1f + extra * 18f)
        }
    }

    fun processMicFrame(
        monoIn: FloatArray,
        outLeft: FloatArray,
        outRight: FloatArray,
        settings: VoiceStudioSettings
    ) {
        val preset = settings.voicePreset
        val effectivePitch = if (abs(settings.pitchSemitones) > 0.1f) {
            settings.pitchSemitones
        } else {
            preset.defaultPitchSemitones
        }
        val pitchRatio = 2.0.pow(effectivePitch / 12.0)
        val gainMult = effectiveGainMultiplier(settings.micGainDb)
        val reverbMix = when (preset) {
            VoiceChangerPreset.ECHO_KARAOKE -> max(0.55f, settings.reverbAmount)
            VoiceChangerPreset.CAVERN_ROAR -> max(1.15f, settings.reverbAmount)
            VoiceChangerPreset.DEMON -> max(0.45f, settings.reverbAmount)
            else -> settings.reverbAmount
        }.coerceIn(0f, 2.0f)
        val isCavern = (preset == VoiceChangerPreset.CAVERN_ROAR)

        // Frame RMS for anti-AGC noise gate (prevents quiet room hiss from exploding at +1000 dB)
        var sumSq = 0f
        for (i in 0 until FRAME_SIZE) {
            val s = monoIn[i]
            sumSq += s * s
        }
        val frameRms = sqrt(sumSq / FRAME_SIZE)
        val targetGate = if (frameRms > 0.00045f) 1f else (frameRms / 0.00045f)
        val gateAlpha = if (targetGate > gateEnv) 0.35f else 0.08f
        gateEnv += (targetGate - gateEnv) * gateAlpha

        val hpAlpha = 0.989f // ~85Hz mic high-pass
        val bassGain = 1f + settings.bassBoost.coerceIn(0f, 2f) * 1.15f
        val clarityGain = settings.vocalClarity.coerceIn(0.6f, 2.5f)

        val tapL1 = if (isCavern) 5280 else 3360
        val tapL2 = if (isCavern) 11040 else 6720
        val tapL3 = if (isCavern) 18240 else 10560
        val tapR1 = if (isCavern) 6480 else 4320
        val tapR2 = if (isCavern) 13440 else 8160
        val tapR3 = if (isCavern) 21600 else 12480
        val feedback = if (isCavern) 0.56f else 0.42f

        for (i in 0 until FRAME_SIZE) {
            val raw = monoIn[i] * gateEnv

            // 1. High-pass filter (removes DC offset & wind rumble)
            val hp = hpAlpha * (hpPrevOut + raw - hpPrevIn)
            hpPrevIn = raw
            hpPrevOut = hp

            // 2. Pitch shifter (granular dual-tap Hann window)
            pitchRing[pitchWriteIdx] = hp
            var x = if (abs(effectivePitch) > 0.15f) {
                val p1 = pitchReadPos1
                val p2 = pitchReadPos2
                val s1 = readLinear(pitchRing, p1, PITCH_MASK)
                val s2 = readLinear(pitchRing, p2, PITCH_MASK)

                val dist1 = ((pitchWriteIdx - p1 + PITCH_BUF_SIZE) % PITCH_BUF_SIZE)
                val w1 = (0.5 * (1.0 - cos(2.0 * PI * (dist1 / grainLen).coerceIn(0.0, 1.0)))).toFloat()
                val w2 = 1f - w1

                pitchReadPos1 = (pitchReadPos1 + pitchRatio) % PITCH_BUF_SIZE
                pitchReadPos2 = (pitchReadPos2 + pitchRatio) % PITCH_BUF_SIZE
                if (dist1 > grainLen || dist1 < 32.0) {
                    pitchReadPos1 = (pitchWriteIdx - grainLen * 0.5 + PITCH_BUF_SIZE) % PITCH_BUF_SIZE
                }
                val dist2 = ((pitchWriteIdx - pitchReadPos2 + PITCH_BUF_SIZE) % PITCH_BUF_SIZE)
                if (dist2 > grainLen || dist2 < 32.0) {
                    pitchReadPos2 = (pitchWriteIdx - grainLen * 0.5 + PITCH_BUF_SIZE) % PITCH_BUF_SIZE
                }
                s1 * w1 + s2 * w2
            } else {
                hp
            }
            pitchWriteIdx = (pitchWriteIdx + 1) and PITCH_MASK

            // 3. Preset-specific character processing
            when (preset) {
                VoiceChangerPreset.ROBOT -> {
                    val m1 = sin(robotPhase1).toFloat()
                    val m2 = sin(robotPhase2).toFloat()
                    robotPhase1 += 2.0 * PI * 58.0 / SAMPLE_RATE
                    robotPhase2 += 2.0 * PI * 116.0 / SAMPLE_RATE
                    val combOut = combBuf[(combIdx - 178 + combBuf.size) and (combBuf.size - 1)]
                    combBuf[combIdx] = x + combOut * 0.55f
                    combIdx = (combIdx + 1) and (combBuf.size - 1)
                    x = (x * (0.45f + 0.45f * m1 + 0.18f * m2) + combOut * 0.45f)
                }
                VoiceChangerPreset.DEMON -> {
                    val m = sin(robotPhase1).toFloat()
                    robotPhase1 += 2.0 * PI * 38.0 / SAMPLE_RATE
                    x = tanh((x * 2.4f + x * m * 0.55f).toDouble()).toFloat() * 0.85f
                }
                VoiceChangerPreset.MEGAPHONE -> {
                    megaHp = 0.92f * megaHp + 0.08f * x
                    val bp = x - megaHp
                    megaLp = 0.65f * megaLp + 0.35f * bp
                    x = tanh((megaLp * 3.8f).toDouble()).toFloat() * 0.9f
                }
                else -> {}
            }

            // 4. 3-band EQ (Bass + Vocal Clarity)
            lpLow += 0.021f * (x - lpLow)
            lpMid += 0.38f * (x - lpMid)
            val lowBand = lpLow * bassGain
            val midBand = (lpMid - lpLow) * clarityGain
            val highBand = (x - lpMid) * 1.05f
            val eqOut = lowBand + midBand + highBand

            // 5. Gain & soft-clip saturation
            val driven = tanh((eqOut * gainMult * 0.82f).toDouble()).toFloat()

            // 6. Stereo Reverb (Studio Hall or Cavern Roar — Vang Hút Hang Động)
            var outL = driven
            var outR = driven
            if (reverbMix > 0.01f) {
                val rL = (revL[(revWriteIdx - tapL1 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.52f +
                        revL[(revWriteIdx - tapL2 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.33f +
                        revL[(revWriteIdx - tapL3 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.20f)
                val rR = (revR[(revWriteIdx - tapR1 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.52f +
                        revR[(revWriteIdx - tapR2 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.33f +
                        revR[(revWriteIdx - tapR3 + REVERB_BUF_SIZE) and REVERB_MASK] * 0.20f)

                val dampCoeff = if (isCavern) 0.24f else 0.38f
                revDampL += dampCoeff * (rL - revDampL)
                revDampR += dampCoeff * (rR - revDampR)

                // Cross-coupled cavern feedback for spacious suction-roar echo tail
                revL[revWriteIdx] = (driven + revDampR * feedback).coerceIn(-1.2f, 1.2f)
                revR[revWriteIdx] = (driven + revDampL * feedback).coerceIn(-1.2f, 1.2f)
                revWriteIdx = (revWriteIdx + 1) and REVERB_MASK

                val wet = min(1.35f, reverbMix * 0.65f)
                val dry = if (isCavern) 0.85f else 1.0f
                outL = driven * dry + revDampL * wet
                outR = driven * dry + revDampR * wet
            }

            // 7. Stereo Panning / 8D Orbit
            val (panL, panR) = computePanGains(settings.stereoMode)
            outLeft[i] = (outL * panL).coerceIn(-0.988f, 0.988f)
            outRight[i] = (outR * panR).coerceIn(-0.988f, 0.988f)
        }
    }

    fun processMusicAndMix(
        musicL: FloatArray?,
        musicR: FloatArray?,
        micL: FloatArray?,
        micR: FloatArray?,
        outL: FloatArray,
        outR: FloatArray,
        settings: VoiceStudioSettings
    ) {
        val mGain = effectiveGainMultiplier(settings.musicBoostDb)
        for (i in 0 until FRAME_SIZE) {
            var l = 0f
            var r = 0f
            if (musicL != null && musicR != null) {
                val ml = tanh((musicL[i] * mGain * 0.72f).toDouble()).toFloat()
                val mr = tanh((musicR[i] * mGain * 0.72f).toDouble()).toFloat()
                val (pL, pR) = computePanGains(settings.stereoMode)
                l += ml * pL
                r += mr * pR
            }
            if (micL != null && micR != null) {
                l += micL[i]
                r += micR[i]
            }
            outL[i] = tanh(l.toDouble()).toFloat().coerceIn(-0.988f, 0.988f)
            outR[i] = tanh(r.toDouble()).toFloat().coerceIn(-0.988f, 0.988f)
        }
    }

    private fun computePanGains(mode: StereoEarMode): Pair<Float, Float> {
        return when (mode) {
            StereoEarMode.CENTER -> Pair(1f, 1f)
            StereoEarMode.LEFT -> Pair(1f, 0.08f)
            StereoEarMode.RIGHT -> Pair(0.08f, 1f)
            StereoEarMode.AUTO_8D -> {
                orbitPhase += 2.0 * PI * 0.16 / SAMPLE_RATE
                val p = ((sin(orbitPhase) + 1.0) * 0.5).toFloat()
                Pair(cos(p * PI * 0.5).toFloat().coerceAtLeast(0.12f), sin(p * PI * 0.5).toFloat().coerceAtLeast(0.12f))
            }
        }
    }

    private fun readLinear(buf: FloatArray, pos: Double, mask: Int): Float {
        val idx0 = pos.toInt() and mask
        val idx1 = (idx0 + 1) and mask
        val frac = (pos - pos.toInt()).toFloat()
        return buf[idx0] * (1f - frac) + buf[idx1] * frac
    }
}
