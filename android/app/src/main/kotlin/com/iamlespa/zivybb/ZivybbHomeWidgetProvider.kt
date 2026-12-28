package com.iamlespa.zivybb

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.view.KeyEvent
import android.widget.RemoteViews
import com.ryanheise.audioservice.MediaButtonReceiver

/**
 * Home-screen media control widget for Zivybb (TODO 2).
 *
 * Displays the current track's title and artist alongside Previous, Play/Pause,
 * and Next transport buttons that dispatch media key events directly to
 * `audio_service`'s [MediaButtonReceiver].
 */
class ZivybbHomeWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val title = prefs.getString(KEY_TITLE, null)
        val artist = prefs.getString(KEY_ARTIST, null)
        val isPlaying = prefs.getBoolean(KEY_IS_PLAYING, false)
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(
                appWidgetId,
                buildRemoteViews(context, title, artist, isPlaying),
            )
        }
    }

    companion object {
        private const val PREFS_NAME = "zivybb_home_widget"
        private const val KEY_TITLE = "title"
        private const val KEY_ARTIST = "artist"
        private const val KEY_IS_PLAYING = "is_playing"

        fun updateAllWidgets(
            context: Context,
            title: String?,
            artist: String?,
            isPlaying: Boolean,
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_TITLE, title)
                .putString(KEY_ARTIST, artist)
                .putBoolean(KEY_IS_PLAYING, isPlaying)
                .apply()

            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, ZivybbHomeWidgetProvider::class.java),
            )
            if (ids.isEmpty()) return
            val views = buildRemoteViews(context, title, artist, isPlaying)
            for (id in ids) {
                manager.updateAppWidget(id, views)
            }
        }

        private fun buildRemoteViews(
            context: Context,
            title: String?,
            artist: String?,
            isPlaying: Boolean,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.zivybb_home_widget)
            val resolvedTitle = if (title.isNullOrBlank()) "Zivybb Music" else title
            val resolvedArtist = if (artist.isNullOrBlank()) {
                if (title.isNullOrBlank()) "Tap to open player" else "Unknown Artist"
            } else {
                artist
            }

            views.setTextViewText(R.id.widget_title, resolvedTitle)
            views.setTextViewText(R.id.widget_artist, resolvedArtist)
            views.setImageViewResource(
                R.id.widget_btn_play_pause,
                if (isPlaying) android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play,
            )

            val immutableFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE
            } else {
                0
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val launchPending = PendingIntent.getActivity(
                context,
                100,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag,
            )
            views.setOnClickPendingIntent(R.id.widget_root, launchPending)

            views.setOnClickPendingIntent(
                R.id.widget_btn_prev,
                mediaKeyPendingIntent(
                    context,
                    requestCode = 101,
                    keyCode = KeyEvent.KEYCODE_MEDIA_PREVIOUS,
                    immutableFlag = immutableFlag,
                ),
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_play_pause,
                mediaKeyPendingIntent(
                    context,
                    requestCode = 102,
                    keyCode = KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                    immutableFlag = immutableFlag,
                ),
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_next,
                mediaKeyPendingIntent(
                    context,
                    requestCode = 103,
                    keyCode = KeyEvent.KEYCODE_MEDIA_NEXT,
                    immutableFlag = immutableFlag,
                ),
            )

            return views
        }

        private fun mediaKeyPendingIntent(
            context: Context,
            requestCode: Int,
            keyCode: Int,
            immutableFlag: Int,
        ): PendingIntent {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                component = ComponentName(context, MediaButtonReceiver::class.java)
                putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag,
            )
        }
    }
}

