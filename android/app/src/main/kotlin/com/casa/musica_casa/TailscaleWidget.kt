package com.casa.musica_casa

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.widget.RemoteViews
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Widget de pantalla de inicio para prender/apagar Tailscale sin abrir apps.
 * Usa las órdenes públicas de la app de Tailscale (CONNECT_VPN / DISCONNECT_VPN).
 */
class TailscaleWidget : AppWidgetProvider() {

    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        render(ctx, null, isVpnOn(ctx))
    }

    override fun onReceive(ctx: Context, intent: Intent) {
        super.onReceive(ctx, intent)
        if (intent.action != ACTION_TOGGLE) return
        val on = isVpnOn(ctx)
        val order = Intent(if (on) DISCONNECT else CONNECT).apply {
            setClassName(TS_PKG, "$TS_PKG.IPNReceiver")
            addFlags(Intent.FLAG_INCLUDE_STOPPED_PACKAGES or Intent.FLAG_RECEIVER_FOREGROUND)
        }
        ctx.sendBroadcast(order)
        render(ctx, if (on) "Apagando…" else "Conectando…", !on)

        // revisar el estado real unos segundos después
        val pending = goAsync()
        val h = Handler(Looper.getMainLooper())
        h.postDelayed({ render(ctx, null, isVpnOn(ctx)) }, 2500)
        h.postDelayed({
            val now = isVpnOn(ctx)
            // si no cambió, MIUI probablemente bloqueó a Tailscale
            render(ctx, if (now == on) "No respondió · abre Tailscale" else null, now)
            pending.finish()
        }, 8000)
    }

    companion object {
        private const val ACTION_TOGGLE = "com.casa.musica_casa.TOGGLE_TAILSCALE"
        private const val TS_PKG = "com.tailscale.ipn"
        private const val CONNECT = "com.tailscale.ipn.CONNECT_VPN"
        private const val DISCONNECT = "com.tailscale.ipn.DISCONNECT_VPN"

        /** Tailscale está encendido si hay una interfaz activa con IP 100.64.0.0/10. */
        fun isVpnOn(ctx: Context): Boolean {
            return try {
                NetworkInterface.getNetworkInterfaces()?.toList().orEmpty().any { nif ->
                    nif.isUp && nif.inetAddresses.toList().any { addr ->
                        val b = addr.address
                        addr is Inet4Address && (b[0].toInt() and 0xFF) == 100 &&
                            (b[1].toInt() and 0xC0) == 64
                    }
                }
            } catch (e: Exception) {
                false
            }
        }

        fun render(ctx: Context, status: String?, on: Boolean) {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, TailscaleWidget::class.java))
            if (ids.isEmpty()) return
            val tap = PendingIntent.getBroadcast(
                ctx, 0,
                Intent(ctx, TailscaleWidget::class.java).setAction(ACTION_TOGGLE),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val v = RemoteViews(ctx.packageName, R.layout.widget_tailscale).apply {
                setInt(R.id.root, "setBackgroundResource",
                    if (on) R.drawable.widget_bg_on else R.drawable.widget_bg_off)
                setImageViewResource(R.id.icon, if (on) R.drawable.ic_ts_on else R.drawable.ic_ts_off)
                setTextViewText(R.id.status, status ?: if (on) "Conectado" else "Apagado")
                setTextColor(R.id.title, if (on) 0xFF102A16.toInt() else 0xFFE8E4F0.toInt())
                setTextColor(R.id.status, if (on) 0xFF24452B.toInt() else 0xFFB9B2C9.toInt())
                setOnClickPendingIntent(R.id.root, tap)
            }
            mgr.updateAppWidget(ids, v)
        }
    }
}
