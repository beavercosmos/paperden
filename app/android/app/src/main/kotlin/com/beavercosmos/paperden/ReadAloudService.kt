package com.beavercosmos.paperden

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.IBinder

/** Tells Android that reading aloud is going on, and shows its buttons on the lock screen. */
class ReadAloudService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NUMBER, notification(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        when (intent?.action) {
            TOGGLE -> ReadAloud.toggle()
            NEXT -> ReadAloud.skip(1)
            BACK -> ReadAloud.skip(-1)
            STOP -> ReadAloud.stop()
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val NUMBER = 1
        private const val CHANNEL = "reading"
        private const val TOGGLE = "toggle"
        private const val NEXT = "next"
        private const val BACK = "back"
        private const val STOP = "stop"

        fun refresh(context: Context) {
            if (ReadAloud.session != null) {
                context.getSystemService(NotificationManager::class.java).notify(NUMBER, notification(context))
            }
        }

        private fun notification(context: Context): Notification {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Reading aloud", NotificationManager.IMPORTANCE_LOW),
            )
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE,
            )
            val style = Notification.MediaStyle().setShowActionsInCompactView(0, 1, 2)
            ReadAloud.session?.let { style.setMediaSession(it.sessionToken) }
            return Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_reading)
                .setContentTitle(ReadAloud.titleNow())
                .setContentText(if (ReadAloud.playing) "Reading aloud" else "Paused")
                .setContentIntent(open)
                .setOngoing(ReadAloud.playing)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setStyle(style)
                .addAction(button(context, BACK, "Sentence before", android.R.drawable.ic_media_previous))
                .addAction(
                    if (ReadAloud.playing) button(context, TOGGLE, "Pause", android.R.drawable.ic_media_pause)
                    else button(context, TOGGLE, "Read on", android.R.drawable.ic_media_play),
                )
                .addAction(button(context, NEXT, "Next sentence", android.R.drawable.ic_media_next))
                .addAction(button(context, STOP, "Stop reading", android.R.drawable.ic_menu_close_clear_cancel))
                .build()
        }

        private fun button(context: Context, action: String, name: String, icon: Int): Notification.Action {
            val tap = PendingIntent.getService(
                context, action.hashCode(),
                Intent(context, ReadAloudService::class.java).setAction(action),
                PendingIntent.FLAG_IMMUTABLE,
            )
            return Notification.Action.Builder(Icon.createWithResource(context, icon), name, tap).build()
        }
    }
}
