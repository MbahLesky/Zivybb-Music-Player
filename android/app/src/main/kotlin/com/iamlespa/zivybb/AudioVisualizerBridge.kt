package com.iamlespa.zivybb

import android.media.audiofx.Visualizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Streams real frequency-band levels to Dart, so the wave visualizer can
 * react to the audio actually playing rather than to a simulated waveform.
 *
 * Wraps [android.media.audiofx.Visualizer], attached to the audio session
 * `just_audio` reports via `androidAudioSessionId`. That API is what requires
 * the RECORD_AUDIO permission — it can observe the output mix — which is why
 * the whole feature is opt-in and the Dart side only starts this after the
 * user has enabled it and granted the permission.
 *
 * The FFT is folded down to [BAND_COUNT] logarithmically-spaced bands here
 * rather than in Dart: it keeps ~20 messages a second down to a small array
 * instead of a few hundred floats, and log spacing matches how pitch is
 * perceived, so the low end doesn't collapse into a single bar.
 */
class AudioVisualizerBridge(messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val METHOD_CHANNEL = "com.lespa.zivybb/visualizer"
        private const val EVENT_CHANNEL = "com.lespa.zivybb/visualizer_events"

        /** Number of bands handed to Dart. Matches the visualizer's bar count. */
        private const val BAND_COUNT = 32

        /**
         * Ignore the lowest bins: bin 0 is DC and the first couple carry
         * rumble and encoder noise that would otherwise peg the first bar.
         */
        private const val FIRST_BIN = 2

        /**
         * Extra gain applied to the highest band relative to the lowest, to
         * offset music's natural bass-heavy spectral tilt.
         */
        private const val TREBLE_TILT = 2.5
    }

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var visualizer: Visualizer? = null
    private var eventSink: EventChannel.EventSink? = null

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun dispose() {
        stopCapture()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val sessionId = call.argument<Int>("sessionId")
                if (sessionId == null) {
                    result.error("no_session", "sessionId is required", null)
                    return
                }
                try {
                    startCapture(sessionId)
                    result.success(true)
                } catch (error: Throwable) {
                    // Creating a Visualizer fails on plenty of real devices —
                    // permission revoked, the effect being unavailable, or
                    // another app already holding the session. None of those
                    // should break playback, so report it and let Dart fall
                    // back to the simulated waveform.
                    stopCapture()
                    result.error("unavailable", error.message, null)
                }
            }
            "stop" -> {
                stopCapture()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun startCapture(sessionId: Int) {
        stopCapture()

        val created = Visualizer(sessionId).apply {
            // Largest capture the device allows: more FFT bins means the log
            // banding below has something to work with at the low end.
            captureSize = Visualizer.getCaptureSizeRange()[1]
        }
        visualizer = created

        created.setDataCaptureListener(
            object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(
                    v: Visualizer?,
                    waveform: ByteArray?,
                    samplingRate: Int,
                ) = Unit

                override fun onFftDataCapture(
                    v: Visualizer?,
                    fft: ByteArray?,
                    samplingRate: Int,
                ) {
                    if (fft != null) emitBands(fft)
                }
            },
            // Fastest the device will give us. Dart smooths and interpolates
            // between frames, so a ~20Hz feed still animates at 60fps.
            Visualizer.getMaxCaptureRate(),
            /* waveform = */ false,
            /* fft = */ true,
        )
        created.enabled = true
    }

    private fun stopCapture() {
        visualizer?.let { existing ->
            try {
                existing.enabled = false
                existing.release()
            } catch (_: Throwable) {
                // Already released or in a bad state; nothing useful to do.
            }
        }
        visualizer = null
    }

    /**
     * Folds the raw FFT into [BAND_COUNT] log-spaced magnitudes in 0..1.
     *
     * The byte array is interleaved real/imaginary pairs, except for the two
     * ends: `fft[0]` is the DC real part and `fft[1]` the Nyquist real part,
     * neither of which has an imaginary partner.
     */
    private fun emitBands(fft: ByteArray) {
        val sink = eventSink ?: return
        val binCount = fft.size / 2
        if (binCount <= FIRST_BIN) return

        val bands = DoubleArray(BAND_COUNT)
        val usableBins = binCount - FIRST_BIN

        for (band in 0 until BAND_COUNT) {
            // Log-spaced edges so bass occupies as many bands as treble.
            val start = logBin(band, usableBins) + FIRST_BIN
            val end = logBin(band + 1, usableBins) + FIRST_BIN
            val last = max(start + 1, min(end, binCount))

            var peak = 0.0
            for (bin in start until last) {
                val real = fft[bin * 2].toInt()
                val imaginary = fft[bin * 2 + 1].toInt()
                peak = max(peak, hypot(real.toDouble(), imaginary.toDouble()))
            }

            // Magnitudes are roughly 0..128 per component. Gate out the 1-2 LSB
            // quantization noise floor (peak <= 3.0) so silent intros and pauses
            // stay at 0.0 instead of flickering up to ~20%, and apply a gentle
            // power curve so quiet songs stay low while loud beats reach 1.0.
            //
            // Music carries far more energy in the bass than the treble (roughly
            // -3 dB per octave), so without compensation the left-hand bars sit
            // tall and the right-hand ones barely move. The tilt below lifts the
            // upper bands back up (1x at the bass, ~3.5x at the top) so the
            // spectrum reads balanced. Applied after the gate so it never
            // amplifies noise into a signal.
            val noiseFloor = 3.0
            val normalized = if (peak <= noiseFloor) {
                0.0
            } else {
                val position = band.toDouble() / (BAND_COUNT - 1)
                val tilt = 1.0 + TREBLE_TILT * position.pow(1.2)
                (ln(peak * tilt / noiseFloor) / ln(128.0 / noiseFloor))
                    .coerceIn(0.0, 1.0)
                    .pow(1.25)
            }
            bands[band] = normalized
        }

        sink.success(bands.toList())
    }

    /** Bin index for the [band]th log-spaced edge across [usableBins]. */
    private fun logBin(band: Int, usableBins: Int): Int {
        val fraction = band.toDouble() / BAND_COUNT
        // usableBins^fraction spreads edges geometrically from 1 to usableBins.
        return (usableBins.toDouble().pow(fraction) - 1.0)
            .coerceIn(0.0, (usableBins - 1).toDouble())
            .toInt()
    }
}
