package app.echoread.android.speech

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import app.echoread.android.MainActivity
import app.echoread.android.core.L10n

/**
 * Foreground service keeping offline TTS alive with lockscreen & notification controls.
 */
class SpeechForegroundService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun updateWakeLock(shouldHold: Boolean) {
        try {
            if (shouldHold) {
                val wl = wakeLock ?: (getSystemService(Context.POWER_SERVICE) as? PowerManager)
                    ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "EchoRead:AudiobookPlayback")
                    ?.apply { setReferenceCounted(false) }
                    ?.also { wakeLock = it }
                if (wl != null && !wl.isHeld) {
                    // Bounded 4-hour safety timeout; renewed on active playback and released immediately on pause/stop
                    wl.acquire(4L * 60L * 60L * 1000L)
                }
            } else {
                releaseWakeLock()
            }
        } catch (_: Exception) {
            // Best-effort guard; never crash on OEM power-manager quirks
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseWakeLock()
                activeController?.stop()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE -> {
                activeController?.togglePlayPause()
                val playingNow = activeController?.uiState?.value?.state == SpeechPlayState.PLAYING
                updateWakeLock(playingNow)
                updateNotification(
                    bookTitle = intent.getStringExtra(EXTRA_BOOK) ?: lastBookTitle,
                    chapterTitle = intent.getStringExtra(EXTRA_CHAPTER) ?: lastChapterTitle,
                    isPlaying = playingNow
                )
                return START_STICKY
            }
            else -> {
                val book = intent?.getStringExtra(EXTRA_BOOK) ?: L10n.t("阅声", "EchoRead")
                val chapter = intent?.getStringExtra(EXTRA_CHAPTER) ?: L10n.t("正在离线朗读", "Playing offline audiobook")
                val playing = intent?.getBooleanExtra(EXTRA_PLAYING, true) ?: true
                lastBookTitle = book
                lastChapterTitle = chapter
                updateWakeLock(playing)
                ensureChannel()
                val notification = buildNotification(book, chapter, playing)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                return START_STICKY
            }
        }
    }

    private fun updateNotification(bookTitle: String, chapterTitle: String, isPlaying: Boolean) {
        val mgr = getSystemService(NotificationManager::class.java)
        mgr.notify(NOTIFICATION_ID, buildNotification(bookTitle, chapterTitle, isPlaying))
    }

    private fun ensureChannel() {
        val mgr = getSystemService(NotificationManager::class.java)
        if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                L10n.t("阅声离线听书", "EchoRead Offline Audiobook"),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = L10n.t("后台与锁屏离线朗读控制", "Background & lock screen speech playback controls")
                setShowBadge(false)
            }
            mgr.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(bookTitle: String, chapterTitle: String, isPlaying: Boolean): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val toggleIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, SpeechForegroundService::class.java).apply { action = ACTION_TOGGLE },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = PendingIntent.getService(
            this,
            2,
            Intent(this, SpeechForegroundService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_silent_mode_off)
            .setContentTitle(bookTitle)
            .setContentText(chapterTitle)
            .setContentIntent(openIntent)
            .setOngoing(isPlaying)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .addAction(
                if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (isPlaying) L10n.t("暂停", "Pause") else L10n.t("继续", "Resume"),
                toggleIntent
            )
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, L10n.t("停止", "Stop"), stopIntent)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "echoread_speech_channel"
        private const val NOTIFICATION_ID = 2401
        private const val ACTION_TOGGLE = "app.echoread.android.ACTION_TOGGLE"
        private const val ACTION_STOP = "app.echoread.android.ACTION_STOP"
        private const val EXTRA_BOOK = "book"
        private const val EXTRA_CHAPTER = "chapter"
        private const val EXTRA_PLAYING = "playing"

        @Volatile
        var activeController: ReaderSpeechController? = null
        private var lastBookTitle = "EchoRead"
        private var lastChapterTitle = ""

        fun sync(context: Context, bookTitle: String, chapterTitle: String, isPlaying: Boolean) {
            try {
                val intent = Intent(context, SpeechForegroundService::class.java).apply {
                    putExtra(EXTRA_BOOK, bookTitle)
                    putExtra(EXTRA_CHAPTER, chapterTitle)
                    putExtra(EXTRA_PLAYING, isPlaying)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Ignore if background service start is restricted by OEM battery saver
            }
        }

        fun stopService(context: Context) {
            try {
                context.stopService(Intent(context, SpeechForegroundService::class.java))
            } catch (_: Exception) {
            }
        }
    }
}
