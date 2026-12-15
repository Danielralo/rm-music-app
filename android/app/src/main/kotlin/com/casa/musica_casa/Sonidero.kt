package com.casa.musica_casa

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Modo sonidero: lo que entra por el micrófono del teléfono sale en vivo por
 * donde suena la música (el carro o la bocina Bluetooth), con eco opcional.
 * La música la baja/sube Flutter; aquí solo va la voz.
 */
class Sonidero(private val onLevel: (Double) -> Unit) {
    @Volatile var gain = 2.0f      // volumen de la voz (1 = tal cual)
    @Volatile var echo = true      // eco de sonidero
    @Volatile var open = false     // micrófono abierto (si no, silencio)
    @Volatile private var running = false
    private var thread: Thread? = null
    private val main = Handler(Looper.getMainLooper())

    val active get() = running

    fun start() {
        if (running) return
        running = true
        thread = Thread({ loop() }, "sonidero").apply {
            priority = Thread.MAX_PRIORITY
            start()
        }
    }

    fun stop() {
        running = false
        open = false
        thread?.join(500)
        thread = null
    }

    @Suppress("MissingPermission") // el permiso se pide antes de arrancar
    private fun loop() {
        val rate = 48000
        val chunk = 256 // ~5 ms
        val minIn = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val minOut = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        var rec: AudioRecord? = null
        var out: AudioTrack? = null
        try {
            // MIC: el micrófono del teléfono, aunque haya Bluetooth (no usa el del carro)
            rec = AudioRecord(MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT, maxOf(minIn, chunk * 4))
            out = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA) // sale por donde va la música
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build())
                .setAudioFormat(AudioFormat.Builder()
                    .setSampleRate(rate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build())
                .setBufferSizeInBytes(maxOf(minOut, chunk * 4))
                .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            rec.startRecording()
            out.play()

            val buf = ShortArray(chunk)
            // eco: 230 ms de retraso, cada repetición más baja
            val delay = FloatArray(rate * 230 / 1000)
            var di = 0
            var env = 0f          // abre/cierra el micro sin "clic"
            var limit = 1f        // limitador para no tronar la bocina
            var levelAcc = 0.0
            var levelN = 0
            var lastLevel = 0L
            while (running) {
                val n = rec.read(buf, 0, chunk)
                if (n <= 0) continue
                val target = if (open) 1f else 0f
                val g = gain
                val useEcho = echo
                for (i in 0 until n) {
                    env += (target - env) * 0.002f
                    var x = buf[i] / 32768f * g * env
                    levelAcc += (x * x).toDouble()
                    val d = delay[di]
                    val y = if (useEcho) x + d * 0.55f else x
                    delay[di] = if (useEcho) x + d * 0.42f else 0f
                    di = (di + 1) % delay.size
                    // limitador suave
                    val a = abs(y) * limit
                    if (a > 0.9f) limit *= 0.9f / a
                    else limit += (1f - limit) * 0.0005f
                    x = (y * limit).coerceIn(-1f, 1f)
                    buf[i] = (x * 32767f).toInt().toShort()
                }
                levelN += n
                out.write(buf, 0, n)
                val now = System.currentTimeMillis()
                if (now - lastLevel > 80) {
                    val rms = sqrt(levelAcc / maxOf(1, levelN))
                    levelAcc = 0.0; levelN = 0; lastLevel = now
                    main.post { onLevel(rms.coerceIn(0.0, 1.0)) }
                }
            }
        } catch (e: Exception) {
            running = false
        } finally {
            try { rec?.stop() } catch (_: Exception) {}
            rec?.release()
            try { out?.stop() } catch (_: Exception) {}
            out?.release()
            main.post { onLevel(0.0) }
        }
    }
}
