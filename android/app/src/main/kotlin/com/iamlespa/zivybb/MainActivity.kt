package com.iamlespa.zivybb

import android.content.ContentResolver
import android.content.ContentUris
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

// Extends audio_service's base activity (instead of plain FlutterActivity) so
// this activity shares the same FlutterEngine as the background audio
// service — required for the lock-screen/notification controls to work.
class MainActivity : AudioServiceActivity() {

    private var visualizerBridge: AudioVisualizerBridge? = null
    private var mediaDeleteBridge: MediaDeleteBridge? = null
    private var systemVolumeBridge: SystemVolumeBridge? = null
    private var videoChannel: MethodChannel? = null
    private var videoQueryExecutor: ExecutorService? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val appContext = applicationContext
        val mainHandler = Handler(Looper.getMainLooper())
        val executor = Executors.newSingleThreadExecutor()
        videoQueryExecutor = executor

        visualizerBridge =
            AudioVisualizerBridge(flutterEngine.dartExecutor.binaryMessenger)

        // Deleting a media file needs an Activity from Android 10 on — the
        // user confirms it in a system dialog that answers via
        // onActivityResult — so this bridge is built here rather than being
        // a standalone plugin.
        mediaDeleteBridge =
            MediaDeleteBridge(this, flutterEngine.dartExecutor.binaryMessenger)

        // Now Playing's vertical swipe moves the system media volume, which
        // only AudioManager can reach.
        systemVolumeBridge =
            SystemVolumeBridge(this, flutterEngine.dartExecutor.binaryMessenger)

        // The bundled media-query plugin only reads MediaStore.Audio, so
        // videos-played-as-music (SRS: video audio playback) need their own
        // query. Run off the UI thread so large MediaStore scans never jank.
        videoChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VIDEO_CHANNEL).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "queryVideos" -> {
                            executor.execute {
                                try {
                                    val videos = queryVideos(appContext.contentResolver)
                                    mainHandler.post { result.success(videos) }
                                } catch (error: Throwable) {
                                    mainHandler.post {
                                        result.error(
                                            "video_query_failed",
                                            error.message,
                                            null,
                                        )
                                    }
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
            }

        // Captures only `appContext` (never `this@MainActivity`) so home-screen
        // widget updates continue working during background playback even after
        // the Activity is destroyed, without leaking the Activity.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HOME_WIDGET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateWidget" -> {
                        val title = call.argument<String>("title")
                        val artist = call.argument<String>("artist")
                        val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                        ZivybbHomeWidgetProvider.updateAllWidgets(
                            appContext,
                            title = title,
                            artist = artist,
                            isPlaying = isPlaying,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // Answers the Flutter side's pending delete first; anything the
        // bridge doesn't recognise belongs to a plugin further down.
        if (mediaDeleteBridge?.onActivityResult(requestCode, resultCode) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        // Releases the system Visualizer effect and Activity-scoped channels.
        // Leaking them would keep the audio session captured or retain this
        // Activity past destruction.
        videoChannel?.setMethodCallHandler(null)
        videoChannel = null
        videoQueryExecutor?.shutdownNow()
        videoQueryExecutor = null
        visualizerBridge?.dispose()
        visualizerBridge = null
        mediaDeleteBridge?.dispose()
        mediaDeleteBridge = null
        systemVolumeBridge?.dispose()
        systemVolumeBridge = null
        super.onDestroy()
    }

    private fun queryVideos(resolver: ContentResolver): List<Map<String, Any?>> {
        val columns = mutableListOf(
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DATA,
            MediaStore.Video.Media.TITLE,
            MediaStore.Video.Media.DURATION,
            MediaStore.Video.Media.BUCKET_DISPLAY_NAME,
            MediaStore.Video.Media.DATE_ADDED,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            columns.add(MediaStore.Video.Media.ARTIST)
        }

        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            @Suppress("DEPRECATION")
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }

        val videos = mutableListOf<Map<String, Any?>>()
        resolver.query(
            collection,
            columns.toTypedArray(),
            null,
            null,
            "${MediaStore.Video.Media.TITLE} COLLATE NOCASE ASC",
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Video.Media._ID)
            val dataColumn = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DATA)
            val titleColumn = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.TITLE)
            val durationColumn =
                cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DURATION)
            val bucketColumn =
                cursor.getColumnIndex(MediaStore.Video.Media.BUCKET_DISPLAY_NAME)
            val dateAddedColumn =
                cursor.getColumnIndex(MediaStore.Video.Media.DATE_ADDED)
            val artistColumn = cursor.getColumnIndex("artist")

            while (cursor.moveToNext()) {
                val id = cursor.getLong(idColumn)
                // DATA is deprecated but still populated, and the rest of the
                // app addresses tracks by file path (missing-file detection,
                // folder grouping, backup matching). Fall back to the
                // content:// URI on the rare device that leaves it null.
                val path = cursor.getString(dataColumn)
                    ?: ContentUris.withAppendedId(collection, id).toString()
                videos.add(
                    mapOf(
                        "id" to id.toString(),
                        "filePath" to path,
                        "title" to (cursor.getString(titleColumn) ?: "Unknown"),
                        "durationMs" to cursor.getLong(durationColumn),
                        "album" to if (bucketColumn >= 0) {
                            cursor.getString(bucketColumn)
                        } else {
                            null
                        },
                        "artist" to if (artistColumn >= 0) {
                            cursor.getString(artistColumn)
                        } else {
                            null
                        },
                        // Seconds since the epoch, per MediaStore; Dart
                        // normalizes the devices that report milliseconds.
                        "dateAdded" to if (dateAddedColumn >= 0) {
                            cursor.getLong(dateAddedColumn)
                        } else {
                            null
                        },
                    ),
                )
            }
        }
        return videos
    }

    private companion object {
        const val VIDEO_CHANNEL = "com.lespa.zivybb/video_query"
        const val HOME_WIDGET_CHANNEL = "com.lespa.zivybb/home_widget"
    }
}
