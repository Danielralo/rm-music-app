package com.casa.musica_casa

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Además de la app, da a Flutter: volumen del teléfono, dictado por voz y
 * aviso cuando se conecta/desconecta un aparato de audio Bluetooth (el carro).
 */
class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null
    private var pendingVoice: MethodChannel.Result? = null
    private val audio by lazy { getSystemService(AUDIO_SERVICE) as AudioManager }
    private var handsWanted = false
    private val hands by lazy {
        HandsFree(this,
            onHeard = { texts, final -> channel?.invokeMethod("heard", mapOf("texts" to texts, "final" to final)) },
            onError = { msg -> channel?.invokeMethod("handsFreeError", msg) })
    }

    private var sonideroWanted = false
    private val sonidero by lazy {
        Sonidero(onLevel = { lvl -> channel?.invokeMethod("micLevel", lvl) })
    }

    private fun startSonidero() {
        if (hands.running) hands.stop() // el micro lo usa el sonidero
        sonidero.start()
    }

    private fun stopSonidero() {
        sonidero.stop()
        if (handsWanted && checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED) hands.start()
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = report(added, true)
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = report(removed, false)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "rm/system")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "volume" -> {
                    val steps = call.argument<Int>("steps") ?: 0
                    val dir = if (steps > 0) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER
                    repeat(kotlin.math.abs(steps)) {
                        audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, dir, 0)
                    }
                    result.success(volume())
                }
                "setVolume" -> {
                    val f = (call.argument<Double>("fraction") ?: 0.5).coerceIn(0.0, 1.0)
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(f * max).toInt(), 0)
                    result.success(volume())
                }
                "getVolume" -> result.success(volume())
                "btDevices" -> result.success(btNames(audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)))
                "listen" -> listen(result)
                "appInfo" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    @Suppress("DEPRECATION")
                    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                    result.success(mapOf(
                        "code" to code,
                        "name" to (info.versionName ?: ""),
                        "apk" to applicationInfo.sourceDir,
                    ))
                }
                "installApk" -> result.success(installApk(call.argument<String>("path") ?: ""))
                "outputSwitcher" -> result.success(openOutputSwitcher())
                "handsFree" -> {
                    handsWanted = call.argument<Boolean>("on") ?: false
                    if (!handsWanted) {
                        hands.stop()
                        result.success(true)
                    } else if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED) {
                        hands.start()
                        result.success(true)
                    } else {
                        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), MIC)
                        result.success(false) // se arranca al dar el permiso
                    }
                }
                "sonidero" -> {
                    sonideroWanted = call.argument<Boolean>("on") ?: false
                    if (!sonideroWanted) {
                        stopSonidero()
                        result.success(true)
                    } else if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED) {
                        startSonidero()
                        result.success(true)
                    } else {
                        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), SONIDERO)
                        result.success(false) // arranca al dar el permiso
                    }
                }
                "sonideroSet" -> {
                    call.argument<Boolean>("open")?.let { sonidero.open = it }
                    call.argument<Double>("gain")?.let { sonidero.gain = it.toFloat() }
                    call.argument<Boolean>("echo")?.let { sonidero.echo = it }
                    result.success(sonidero.active)
                }
                else -> result.notImplemented()
            }
        }
        audio.registerAudioDeviceCallback(devices, Handler(Looper.getMainLooper()))
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        audio.unregisterAudioDeviceCallback(devices)
        channel = null
        super.cleanUpFlutterEngine(engine)
    }

    private fun volume(): Map<String, Int> = mapOf(
        "cur" to audio.getStreamVolume(AudioManager.STREAM_MUSIC),
        "max" to audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
    )

    private fun isBtAudio(d: AudioDeviceInfo): Boolean {
        if (!d.isSink) return false
        if (d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP) return true
        return Build.VERSION.SDK_INT >= 31 && d.type == AudioDeviceInfo.TYPE_BLE_HEADSET
    }

    private fun btNames(list: Array<out AudioDeviceInfo>): List<String> =
        list.filter(::isBtAudio).map { it.productName.toString() }.filter { it.isNotBlank() }.distinct()

    private fun report(list: Array<out AudioDeviceInfo>, connected: Boolean) {
        for (name in btNames(list)) {
            channel?.invokeMethod("btAudio", mapOf("name" to name, "connected" to connected))
        }
    }

    /** Abre el instalador de Android con el APK descargado. */
    private fun installApk(path: String): String {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            // primero hay que permitir "instalar apps desconocidas" para RM Music
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            return "permiso"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.archivos", File(path))
        startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        })
        return "ok"
    }

    /**
     * Abre la lista de Android para elegir dónde suena la música (bocina,
     * audífonos, el teléfono…), la misma del botón de la notificación.
     * En Android 13 o anterior no hay una forma oficial: se abre Bluetooth.
     */
    private fun openOutputSwitcher(): String {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                if (android.media.MediaRouter2.getInstance(this).showSystemOutputSwitcher()) return "ok"
            } catch (_: Exception) {
                // algunas capas (MIUI/HyperOS) pueden no tenerlo; abajo va el plan B
            }
        }
        return try {
            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
            "bluetooth"
        } catch (_: ActivityNotFoundException) {
            "error"
        }
    }

    /** Abre el dictado de Google y devuelve lo que entendió (varias opciones). */
    private fun listen(result: MethodChannel.Result) {
        pendingVoice?.success(null)
        pendingVoice = result
        val i = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "es-MX")
            putExtra(RecognizerIntent.EXTRA_PROMPT, "Di: siguiente, sube volumen, pon Grupo Firme…")
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
        }
        try {
            startActivityForResult(i, VOICE)
        } catch (e: ActivityNotFoundException) {
            pendingVoice = null
            result.error("NO_VOICE", "Este teléfono no tiene reconocimiento de voz", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == VOICE) {
            val r = pendingVoice
            pendingVoice = null
            r?.success(
                if (resultCode == RESULT_OK) data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS) else null
            )
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, perms, grants)
        if (code == SONIDERO) {
            if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
                if (sonideroWanted) startSonidero()
                channel?.invokeMethod("sonideroReady", true)
            } else {
                sonideroWanted = false
                channel?.invokeMethod("sonideroReady", false)
            }
            return
        }
        if (code != MIC) return
        if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            if (handsWanted) hands.start()
        } else {
            handsWanted = false
            channel?.invokeMethod("handsFreeError", "Sin permiso del micrófono no puedo escuchar \"Versachi\"")
        }
    }

    // Android no deja usar el micrófono con la app en segundo plano:
    // se pausa al salir y vuelve a escuchar al regresar.
    override fun onStart() {
        super.onStart()
        if (sonideroWanted && checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED) { startSonidero(); return }
        if (handsWanted && checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED) hands.start()
    }

    override fun onStop() {
        if (hands.running) hands.stop()
        if (sonidero.active) sonidero.stop()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        // refresca el widget de Tailscale por si cambió desde otra app
        TailscaleWidget.render(this, null, TailscaleWidget.isVpnOn(this))
    }

    companion object {
        private const val VOICE = 4711
        private const val MIC = 4712
        private const val SONIDERO = 4713
    }
}
