package com.casa.musica_casa

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer

/**
 * Micrófono abierto todo el tiempo (solo en modo carro): escucha sin parar y
 * manda a Flutter cada frase. Flutter decide si empezaba con "Versachi".
 */
class HandsFree(
    private val ctx: Context,
    private val onHeard: (texts: List<String>, final: Boolean) -> Unit,
    private val onError: (String) -> Unit,
) : RecognitionListener {
    private val main = Handler(Looper.getMainLooper())
    private val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var sr: SpeechRecognizer? = null
    private var mutedBeeps = false
    var running = false
        private set

    private val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, "es-MX")
        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
        putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, ctx.packageName)
        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1200L)
    }

    fun start() {
        if (running) return
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) {
            onError("Este teléfono no tiene reconocimiento de voz")
            return
        }
        running = true
        muteBeeps(true)
        sr = create().also { it.setRecognitionListener(this) }
        listen()
    }

    /** El de la app de Google entiende mucho mejor que el de "Servicios de voz". */
    private fun create(): SpeechRecognizer {
        val google = ComponentName(
            "com.google.android.googlequicksearchbox",
            "com.google.android.voicesearch.serviceapi.GoogleRecognitionService"
        )
        return try {
            ctx.packageManager.getServiceInfo(google, 0)
            SpeechRecognizer.createSpeechRecognizer(ctx, google)
        } catch (_: Exception) {
            SpeechRecognizer.createSpeechRecognizer(ctx)
        }
    }

    fun stop() {
        running = false
        main.removeCallbacksAndMessages(null)
        sr?.cancel()
        sr?.destroy()
        sr = null
        muteBeeps(false)
    }

    private fun listen() {
        if (!running) return
        try {
            sr?.startListening(intent)
        } catch (e: Exception) {
            again(1000)
        }
    }

    private fun again(delay: Long) {
        main.removeCallbacksAndMessages(null)
        main.postDelayed({ listen() }, delay)
    }

    /** El reconocedor hace "bip" al empezar/terminar; lo callamos mientras escucha. */
    private fun muteBeeps(mute: Boolean) {
        if (mute == mutedBeeps) return
        val dir = if (mute) AudioManager.ADJUST_MUTE else AudioManager.ADJUST_UNMUTE
        for (stream in intArrayOf(AudioManager.STREAM_NOTIFICATION, AudioManager.STREAM_SYSTEM)) {
            try {
                audio.adjustStreamVolume(stream, dir, 0)
            } catch (_: Exception) {
                // con "No molestar" Android puede no dejar; no pasa nada
            }
        }
        mutedBeeps = mute
    }

    private fun texts(b: Bundle?): List<String> =
        b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.filter { it.isNotBlank() } ?: emptyList()

    override fun onResults(results: Bundle?) {
        val t = texts(results)
        android.util.Log.d("RMVoz", "oído: $t")
        if (t.isNotEmpty()) onHeard(t, true)
        again(50)
    }

    override fun onPartialResults(partial: Bundle?) {
        val t = texts(partial)
        if (t.isNotEmpty()) onHeard(t, false)
    }

    override fun onError(error: Int) {
        android.util.Log.d("RMVoz", "error $error")
        if (!running) return
        when (error) {
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> {
                stop()
                onError("Falta el permiso del micrófono")
            }
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> {
                sr?.cancel()
                again(600)
            }
            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
            SpeechRecognizer.ERROR_SERVER -> again(2000)
            else -> again(100) // silencio o no entendió: volver a escuchar
        }
    }

    override fun onReadyForSpeech(params: Bundle?) {}
    override fun onBeginningOfSpeech() {}
    override fun onRmsChanged(rmsdB: Float) {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onEvent(eventType: Int, params: Bundle?) {}
}
