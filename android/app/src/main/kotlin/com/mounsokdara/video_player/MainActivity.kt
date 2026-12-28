package com.mounsokdara.video_player

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.ClipData
import android.content.BroadcastReceiver
import android.content.ClipDescription
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.drawable.Icon
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.util.Rational
import android.view.WindowManager
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import com.mounsokdara.video_player.accessibility.livecaption.CaptionHub
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

open class MainActivity : FlutterActivity() {
    private val channelName = NativeConstants.CHANNEL
    private val eventName = NativeConstants.EVENTS
    private var wantPip = false
    private var isPlaying = false
    private var keepScreenOn = false
    // Unique per activity, so a second player window never receives these taps.
    private val pipAction: String get() = "$packageName.PIP.${System.identityHashCode(this)}"
    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val command = intent?.getStringExtra("command") ?: return
            emit(mapOf("type" to "media", "action" to command))
        }
    }
    private var pendingOpen: String? = null
    private var pendingOpenName: String? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val io = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val REQ_PICK_TEXT = 7421
    private val reqFolderAccess = 7422
    private var pendingTextPick: MethodChannel.Result? = null
    private var previewRetriever: MediaMetadataRetriever? = null
    private var previewBoundPath: String? = null
    private lateinit var systemBars: SystemBarController
    private lateinit var audioFocus: AudioFocusController
    private lateinit var equalizer: EqualizerController
    private lateinit var appNative: AppNative
    private var libraryWatcher: LibraryWatcher? = null

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqFolderAccess) {
            val tree = data?.data
            if (resultCode == Activity.RESULT_OK && tree != null) {
                try {
                    contentResolver.takePersistableUriPermission(
                        tree,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (ignored: Exception) {
                }
            }
            return
        }
        if (requestCode != REQ_PICK_TEXT) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val r = pendingTextPick ?: return
        pendingTextPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            r.success(null)
            return
        }
        io.execute {
            try {
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                var total = 0
                val stream = contentResolver.openInputStream(uri) ?: throw java.io.IOException("Could not open the file")
                stream.use { inp ->
                    while (true) {
                        val n = inp.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > 8_000_000) throw java.io.IOException("That file is too big for a caption file")
                        out.write(buf, 0, n)
                    }
                }
                val text = String(out.toByteArray(), Charsets.UTF_8)
                mainHandler.post { r.success(text) }
            } catch (t: Throwable) {
                mainHandler.post { r.error("PICK", t.message ?: "Could not read the file", null) }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        systemBars = SystemBarController(this)
        equalizer = EqualizerController(this) { flutterEngine }
        audioFocus = AudioFocusController(
            this,
            mainHandler,
            { action -> emit(mapOf("type" to "media", "action" to action)) },
            { NativeCrashLog.breadcrumb(this, it) },
            isPlaying
        ) { isPlaying = it }
        appNative = AppNative(this, systemBars, audioFocus, equalizer)
        systemBars.enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        systemBars.enableEdgeToEdge()
        ContextCompat.registerReceiver(this, pipReceiver, IntentFilter(pipAction), ContextCompat.RECEIVER_NOT_EXPORTED)
        NativeCrashLog.installHook(this) { emit(it) }
        handleIncoming(intent)
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(pipReceiver)
        } catch (_: Exception) {
        }
        try {
            File(filesDir, NativeConstants.FILE_DIRTY).delete()
            File(filesDir, NativeConstants.FILE_ACTION).writeText("idle")
        } catch (_: Exception) {
        }
        equalizer.release()
        libraryWatcher?.stop()
        libraryWatcher = null
        bindPreview(null)
        audioFocus.release()
        com.mounsokdara.video_player.engine.EngineBridge.release(flutterEngine)
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) systemBars.reapply()
    }

    override fun onResume() {
        super.onResume()
        if (::systemBars.isInitialized) systemBars.reapply()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (::systemBars.isInitialized) systemBars.reapply()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncoming(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        com.mounsokdara.video_player.engine.EngineBridge.register(this, flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    if (events != null) addMediaSink(events)
                    val pending = pendingOpen
                    val pendingName = pendingOpenName
                    pendingOpen = null
                    pendingOpenName = null
                    if (pending != null) {
                        val payload = mutableMapOf<String, Any>("type" to "open", "path" to pending)
                        if (pendingName != null) payload["name"] = pendingName
                        emit(payload)
                    }
                    startLibraryWatcher()
                }

                override fun onCancel(arguments: Any?) {
                    eventSink?.let { removeMediaSink(it) }
                    eventSink = null
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "app.videoplayer/captions")
            .setStreamHandler(CaptionHub)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    if (appNative.handleLocal(call.method, call, result)) return@setMethodCallHandler
                    when (call.method) {
                        "finishViewer" -> {
                            finishViewer()
                            result.success(true)
                        }
                        "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                        "installApk" -> result.success(installApk(call.argument<String>("path")))
                        "sharePaths" -> {
                            @Suppress("UNCHECKED_CAST")
                            val paths = call.argument<List<String>>("paths") ?: emptyList()
                            result.success(sharePaths(paths))
                        }
                        "hasAllFilesAccess" -> {
                            result.success(
                                if (Build.VERSION.SDK_INT >= 30)
                                    Environment.isExternalStorageManager()
                                else
                                    checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                                        android.content.pm.PackageManager.PERMISSION_GRANTED
                            )
                        }
                        "requestAllFilesAccess" -> {
                            if (Build.VERSION.SDK_INT >= 30) {
                                try {
                                    startActivity(
                                        Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
                                            .setData(Uri.parse("package:$packageName"))
                                    )
                                } catch (e: Exception) {
                                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                                }
                            }
                            result.success(true)
                        }
                        "openFolderAccess" -> result.success(openFolderAccess(call.argument<String>("path")))
                        "canManageMedia" -> {
                            result.success(
                                if (Build.VERSION.SDK_INT >= 31) MediaStore.canManageMedia(this) else true
                            )
                        }
                        "requestManageMedia" -> {
                            if (Build.VERSION.SDK_INT >= 31 && !MediaStore.canManageMedia(this)) {
                                startActivity(
                                    Intent(Settings.ACTION_REQUEST_MANAGE_MEDIA).apply {
                                        data = Uri.parse("package:$packageName")
                                    }
                                )
                            }
                            result.success(true)
                        }
                        "listStorageVolumes" -> {
                            val volumes = listVolumes()
                            startLibraryWatcher(volumes)
                            result.success(volumes)
                        }
                        "listVideoFiles" -> {
                            val root = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val hidden = call.argument<Boolean>("includeHidden") ?: false
                            val hiddenOnly = call.argument<Boolean>("hiddenOnly") ?: false
                            val skipNomedia = call.argument<Boolean>("skipNomedia") ?: true
                            val depth = if (hiddenOnly) 8 else 4
                            val budget = if (hiddenOnly) NativeConstants.HIDDEN_SCAN_BUDGET else NativeConstants.SCAN_BUDGET
                            io.execute {
                                try {
                                    val data = LibraryScanner.scan(File(root), depth, hidden, budget, hiddenOnly, skipNomedia)
                                    mainHandler.post { result.success(data) }
                                } catch (t: Throwable) {
                                    mainHandler.post { result.error("SCAN", t.message, null) }
                                }
                            }
                        }
                        "deletePath" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            result.success(deleteMediaFile(path))
                        }
                        "deletePaths" -> {
                            val paths = call.argument<List<String>>("paths") ?: emptyList()
                            var ok = true
                            for (path in paths) {
                                if (!deleteMediaFile(path)) ok = false
                            }
                            result.success(ok)
                        }
                        "renamePath" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val name = call.argument<String>("name")
                                ?: return@setMethodCallHandler result.error("ARG", "name", null)
                            val src = File(path)
                            val dest = File(src.parentFile, name)
                            // A file may replace a file (confirmed in the Rename flow). A folder is never replaced.
                            if ((dest.exists() && !(src.isFile && dest.isFile)) || !src.renameTo(dest)) {
                                result.success(null)
                            } else {
                                try {
                                    MediaScannerConnection.scanFile(this, arrayOf(src.absolutePath, dest.absolutePath), null, null)
                                } catch (_: Exception) {
                                }
                                result.success(dest.absolutePath)
                            }
                        }
                        "scanPaths" -> {
                            val paths = call.argument<List<String>>("paths") ?: emptyList()
                            try {
                                MediaScannerConnection.scanFile(this, paths.toTypedArray(), null, null)
                            } catch (_: Exception) {
                            }
                            result.success(true)
                        }
                        "setKeepScreenOn" -> {
                            keepScreenOn = call.argument<Boolean>("on") ?: false
                            runOnUiThread {
                                if (keepScreenOn) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(true)
                        }
                        "setPlaying" -> {
                            isPlaying = call.argument<Boolean>("on") ?: false
                            audioFocus.setPlaying(isPlaying)
                            runOnUiThread { refreshPipActions() }
                            if (isPlaying) claimPlayback(eventSink)
                            result.success(true)
                        }
                        "enterPip" -> {
                            if (!isPlaying) {
                                Toast.makeText(this, "Play a video first", Toast.LENGTH_SHORT).show()
                                result.success(false)
                            } else {
                                wantPip = true
                                runOnUiThread { enterPipNow() }
                                result.success(true)
                            }
                        }
                        "setPipEnabled" -> {
                            wantPip = call.argument<Boolean>("on") ?: false
                            result.success(wantPip)
                        }
                        "preparePreview" -> {
                            val path = call.argument<String>("path")
                            io.execute { bindPreview(path) }
                            result.success(true)
                        }
                        "setStereoVolume" -> {
                            val left = (call.argument<Double>("left") ?: 1.0).toFloat()
                            val right = (call.argument<Double>("right") ?: 1.0).toFloat()
                            equalizer.setStereoVolume(left, right)
                            result.success(true)
                        }
                        "toast" -> {
                            Toast.makeText(this, call.argument<String>("msg") ?: "", Toast.LENGTH_SHORT).show()
                            result.success(true)
                        }
                        "startBackground" -> {
                            val playing = call.argument<Boolean>("playing") ?: true
                            if (playing) claimPlayback(eventSink)
                            else ownerSink = eventSink ?: ownerSink
                            startPlaybackService(
                                if (PlaybackService.live()) PlaybackService.ACTION_UPDATE else PlaybackService.ACTION_START,
                                call.argument<String>("title") ?: "Video Player",
                                call.argument<String>("artist") ?: "Video Player",
                                playing,
                                call.argument<Int>("positionMs") ?: 0,
                                call.argument<Int>("durationMs") ?: 0
                            )
                            result.success(true)
                        }
                        "updateBackground" -> {
                            if (!PlaybackService.live()) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val playing = call.argument<Boolean>("playing") ?: true
                            if (ownerSink == null) {
                                if (playing) claimPlayback(eventSink) else ownerSink = eventSink
                            }
                            startPlaybackService(
                                PlaybackService.ACTION_UPDATE,
                                call.argument<String>("title") ?: "Video Player",
                                call.argument<String>("artist") ?: "Video Player",
                                playing,
                                call.argument<Int>("positionMs") ?: 0,
                                call.argument<Int>("durationMs") ?: 0
                            )
                            result.success(true)
                        }
                        "stopBackground" -> {
                            stopPlaybackService()
                            result.success(true)
                        }
                        "setForceAlwaysPlay" -> {
                            audioFocus.forceAlwaysPlay = call.argument<Boolean>("on") ?: false
                            result.success(true)
                        }
                        "showTransferNotification" -> {
                            val title = call.argument<String>("title") ?: "Transfer"
                            val text = call.argument<String>("text") ?: ""
                            val progress = call.argument<Int>("progress") ?: 0
                            val max = call.argument<Int>("max") ?: 100
                            showTransferNotification(title, text, progress, max)
                            result.success(true)
                        }
                        "cancelTransferNotification" -> {
                            cancelTransferNotification()
                            result.success(true)
                        }
                        "previewFrame" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val positionMs = call.argument<Int>("positionMs") ?: 0
                            val longEdge = call.argument<Int>("longEdge") ?: 180
                            io.execute {
                                val bytes = previewJpeg(path, positionMs.toLong(), longEdge)
                                mainHandler.post { result.success(bytes) }
                            }
                        }
                        "thumbnailBytes" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val size = call.argument<Int>("size") ?: 240
                            io.execute {
                                val bytes = LibraryScanner.thumbnailJpeg(path, size)
                                mainHandler.post { result.success(bytes) }
                            }
                        }
                        "saveScreenshotFile" -> {
                            val title = call.argument<String>("title") ?: "frame"
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val ext = call.argument<String>("ext") ?: "jpg"
                            val mime = call.argument<String>("mime") ?: "image/jpeg"
                            io.execute {
                                val file = File(path)
                                val saved = try {
                                    saveImageBytes(file.readBytes(), title, ext, mime)
                                } catch (_: Exception) {
                                    null
                                } finally {
                                    file.delete()
                                }
                                mainHandler.post { result.success(saved) }
                            }
                        }
                        "extractFrame" -> {
                            val title = call.argument<String>("title") ?: "frame"
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                            val ext = call.argument<String>("ext") ?: "jpg"
                            val mime = call.argument<String>("mime") ?: "image/jpeg"
                            io.execute {
                                val saved = captureFrame(path, positionMs, title, ext, mime)
                                mainHandler.post { result.success(saved) }
                            }
                        }
                        "listIndexedVideos" -> {
                            io.execute {
                                val list = listIndexedVideos()
                                mainHandler.post { result.success(list) }
                            }
                        }
                        "fileSize" -> {
                            val path = call.argument<String>("path") ?: ""
                            if (path.startsWith("content:")) {
                                result.success(queryOpenableSize(Uri.parse(path)))
                            } else {
                                val f = File(path.removePrefix("file://"))
                                result.success(if (f.exists()) f.length() else 0L)
                            }
                        }
                        "mediaInfo" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            result.success(readMediaInfo(path))
                        }
                        "pendingOpen" -> {
                            val path = pendingOpen
                            val name = pendingOpenName
                            pendingOpen = null
                            pendingOpenName = null
                            if (path == null) {
                                result.success(null)
                            } else {
                                val map = hashMapOf<String, Any>("path" to path)
                                if (name != null) map["name"] = name
                                result.success(map)
                            }
                        }
                        "displayName" -> {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error("ARG", "path", null)
                            if (path.startsWith("content:") || path.startsWith("android.resource:")) {
                                result.success(queryDisplayName(Uri.parse(path)))
                            } else {
                                result.success(File(path).name)
                            }
                        }
                        "lastCrash" -> result.success(NativeCrashLog.readLast(this))
                        "breadcrumb" -> {
                            NativeCrashLog.breadcrumb(this, call.argument<String>("action") ?: "")
                            result.success(true)
                        }
                        "pickTextFile" -> {
                            if (pendingTextPick != null) {
                                return@setMethodCallHandler result.error("BUSY", "A file picker is already open", null)
                            }
                            pendingTextPick = result
                            try {
                                val pick = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "*/*"
                                }
                                @Suppress("DEPRECATION")
                                startActivityForResult(pick, REQ_PICK_TEXT)
                            } catch (t: Throwable) {
                                pendingTextPick = null
                                result.error("PICK", t.message ?: "Could not open the file picker", null)
                            }
                        }
                        "pickerAllowMultiple" -> {
                            result.success(intent?.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false) == true)
                        }
                        "completePick" -> {
                            val path = call.argument<String>("path")
                            val paths = call.argument<List<String>>("paths")
                            result.success(finishPick(path, paths))
                        }
                        "cancelPick" -> {
                            cancelPick()
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Throwable) {
                    NativeCrashLog.write(this, "channel ${call.method}: ${e.message}\n${Log.getStackTraceString(e)}")
                    result.error("ERR", e.message, null)
                }
            }
    }

    private fun bindPreview(path: String?) {
        if (path.isNullOrEmpty()) {
            try { previewRetriever?.release() } catch (_: Exception) {}
            previewRetriever = null
            previewBoundPath = null
            return
        }
        if (path == previewBoundPath && previewRetriever != null) return
        previewScaledOk = true
        try { previewRetriever?.release() } catch (_: Exception) {}
        previewRetriever = null
        previewBoundPath = null
        val r = MediaMetadataRetriever()
        try {
            setRetrieverDataSource(r, path)
            previewRetriever = r
            previewBoundPath = path
        } catch (_: Exception) {
            try { r.release() } catch (_: Exception) {}
        }
    }

    @Suppress("DEPRECATION")
    private fun deleteMediaFile(path: String): Boolean {
        val file = File(path)
        if (tryFileDelete(file)) return true
        val uri = mediaUriForPath(path) ?: return tryFileDelete(file) || !file.exists()
        return try {
            val rows = contentResolver.delete(uri, null, null)
            if (rows > 0) {
                tryFileDelete(file)
                true
            } else {
                tryFileDelete(file) || !file.exists()
            }
        } catch (_: SecurityException) {
            tryFileDelete(file) || !file.exists()
        } catch (_: Exception) {
            tryFileDelete(file) || !file.exists()
        }
    }

    private fun tryFileDelete(file: File): Boolean {
        return try {
            if (!file.exists()) return true
            if (file.isDirectory) {
                val inside = file.walkBottomUp().filter { it.isFile }.map { it.absolutePath }.toList()
                val removed = file.deleteRecursively()
                try {
                    if (inside.isNotEmpty()) MediaScannerConnection.scanFile(this, inside.toTypedArray(), null, null)
                } catch (_: Exception) {
                }
                return removed || !file.exists()
            }
            if (file.delete()) {
                try {
                    MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf("video/*"), null)
                } catch (_: Exception) {
                }
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun mediaUriForPath(path: String): Uri? {
        val name = File(path).name
        val collections = ArrayList<Uri>()
        collections.add(MediaStore.Video.Media.EXTERNAL_CONTENT_URI)
        collections.add(MediaStore.Files.getContentUri("external"))
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                collections.add(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL))
            } catch (_: Exception) {
            }
        }
        val projection = arrayOf(MediaStore.Video.Media._ID)
        for (collection in collections.distinct()) {
            try {
                contentResolver.query(
                    collection,
                    projection,
                    "${MediaStore.MediaColumns.DATA}=?",
                    arrayOf(path),
                    null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        val id = c.getLong(0)
                        return ContentUris.withAppendedId(collection, id)
                    }
                }
            } catch (_: Exception) {
            }
        }
        for (collection in collections.distinct()) {
            try {
                contentResolver.query(
                    collection,
                    projection,
                    "${MediaStore.MediaColumns.DISPLAY_NAME}=?",
                    arrayOf(name),
                    null
                )?.use { c ->
                    if (c.count == 1 && c.moveToFirst()) {
                        val id = c.getLong(0)
                        return ContentUris.withAppendedId(collection, id)
                    }
                }
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun captureFrame(path: String, positionMs: Long, title: String, ext: String, mime: String): String? {
        val retriever = MediaMetadataRetriever()
        return try {
            setRetrieverDataSource(retriever, path)
            val bitmap = retriever.getFrameAtTime(positionMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: retriever.frameAtTime
                ?: return null
            val out = java.io.ByteArrayOutputStream()
            val format = if (mime == "image/png") Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
            bitmap.compress(format, 95, out)
            bitmap.recycle()
            saveImageBytes(out.toByteArray(), title, ext, mime)
        } catch (_: Exception) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun readMediaInfo(path: String): Map<String, Any?> {
        val retriever = MediaMetadataRetriever()
        val map = HashMap<String, Any?>()
        try {
            setRetrieverDataSource(retriever, path)
            fun meta(key: Int) = retriever.extractMetadata(key)
            var width = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            var height = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val duration = meta(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val bitrate = meta(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull() ?: 0
            val mime = meta(MediaMetadataRetriever.METADATA_KEY_MIMETYPE)
            var fps = 0.0
            if (Build.VERSION.SDK_INT >= 23) {
                fps = meta(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toDoubleOrNull() ?: 0.0
            }
            var frames = 0
            if (Build.VERSION.SDK_INT >= 28) {
                frames = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull() ?: 0
            }
            if (fps <= 0 && frames > 0 && duration > 0) fps = frames * 1000.0 / duration
            map["width"] = width
            map["height"] = height
            map["durationMs"] = duration
            map["bitrate"] = bitrate
            map["mime"] = mime
            map["fps"] = fps
            map["frameCount"] = frames
            if (path.startsWith("content:")) {
                val uri = Uri.parse(path)
                if (map["displayName"] == null) map["displayName"] = queryDisplayName(uri)
                val sz = queryOpenableSize(uri)
                if (sz > 0) map["size"] = sz
            } else {
                val f = File(path.removePrefix("file://"))
                if (f.exists()) map["size"] = f.length()
            }
            mergeExtractor(path, map)
        } catch (_: Exception) {
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
        val dur0 = (map["durationMs"] as? Number)?.toLong() ?: 0L
        val w0 = (map["width"] as? Number)?.toInt() ?: 0
        if (map.isEmpty() || (dur0 <= 0L && w0 <= 0)) {
            try {
                mergeExtractor(path, map)
                if (path.startsWith("content:")) {
                    val uri = Uri.parse(path)
                    if (map["displayName"] == null) map["displayName"] = queryDisplayName(uri)
                    val sz = queryOpenableSize(uri)
                    if (sz > 0) map["size"] = sz
                }
            } catch (_: Exception) {
            }
        }
        return map
    }

    private fun mergeExtractor(path: String, map: HashMap<String, Any?>) {
        val extractor = MediaExtractor()
        try {
            setExtractorDataSource(extractor, path)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("video/")) continue
                fun gi(key: String) = if (format.containsKey(key)) format.getInteger(key) else null
                val w = gi(MediaFormat.KEY_WIDTH)
                val h = gi(MediaFormat.KEY_HEIGHT)
                if ((map["width"] as? Int ?: 0) <= 0 && w != null) map["width"] = w
                if ((map["height"] as? Int ?: 0) <= 0 && h != null) map["height"] = h
                val cropL = gi("crop-left") ?: 0
                val cropT = gi("crop-top") ?: 0
                val cropR = gi("crop-right")
                val cropB = gi("crop-bottom")
                var codedW = w ?: (map["width"] as? Int ?: 0)
                var codedH = h ?: (map["height"] as? Int ?: 0)
                if (cropR != null && cropR >= cropL) codedW = maxOf(codedW, cropR + 1)
                if (cropB != null && cropB >= cropT) codedH = maxOf(codedH, cropB + 1)
                map["codedW"] = codedW
                map["codedH"] = codedH
                if (Build.VERSION.SDK_INT >= 29) {
                    val sarW = gi("sar-width")
                    val sarH = gi("sar-height")
                    if (sarW != null && sarH != null && sarW > 0 && sarH > 0) {
                        map["sarNum"] = sarW
                        map["sarDen"] = sarH
                    }
                }
                map["codec"] = mime
                break
            }
        } catch (_: Exception) {
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    /** Finish this activity when the external viewer is closed (returns to the other app). */
    fun finishViewer() {
        try {
            // The viewer can share the library's task; removing that task would close the library too.
            if (isTaskRoot) finishAndRemoveTask() else finish()
        } catch (_: Exception) {
            try {
                finish()
            } catch (_: Exception) {
            }
        }
    }

        private fun handleIncoming(intent: Intent?) {
        if (intent == null) return
        if (intent.action == "com.mounsokdara.video_player.TRANSFER_CANCEL") {
            emit(mapOf("type" to "transfer", "action" to "cancel"))
            return
        }
        if (intent.getBooleanExtra("reveal_transfer", false)) {
            emit(mapOf("type" to "transfer", "action" to "reveal"))
            return
        }
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_VIEW, Intent.ACTION_EDIT -> intent.data
            Intent.ACTION_SEND -> if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            else -> intent.data
        }
        if (uri == null) return
        try {
            val flags = intent.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            if (flags != 0 && "content".equals(uri.scheme, ignoreCase = true)) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: SecurityException) {
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
        }
        val path = resolveUri(uri)
        if (path != null) {
            val name = queryDisplayName(uri)
            pendingOpen = path
            pendingOpenName = name
            val listening = eventSink != null
            val payload = mutableMapOf<String, Any>("type" to "open", "path" to path)
            if (name != null) payload["name"] = name
            emit(payload)
            if (listening) {
                pendingOpen = null
                pendingOpenName = null
            }
        }
    }

    /**
     * Resolve an incoming URI for playback without writing any bytes to the app's
     * cache or temporary storage. content:// and similar URIs are passed through so
     * the native engine can re-query the originating app on every read (MediaExtractor
     * already supports contentResolver-backed sources). file:// stays a plain path.
     * This keeps residual data off the device and treats the origin app as the
     * authoritative stream source.
     */
    private fun resolveUri(uri: Uri): String? {
        when (uri.scheme) {
            "file" -> return uri.path
            "content", "android.resource" -> {
                return uri.toString()
            }
            else -> {
                if (uri.path != null && File(uri.path!!).exists()) return uri.path
                return uri.toString()
            }
        }
    }

    /** Prefer a FileDescriptor for content:// — many providers fail with setDataSource(context, uri) alone. */
    private fun setRetrieverDataSource(retriever: MediaMetadataRetriever, path: String) {
        if (path.startsWith("content:") || path.startsWith("android.resource:")) {
            val uri = Uri.parse(path)
            try {
                contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                    retriever.setDataSource(pfd.fileDescriptor)
                    return
                }
            } catch (_: Exception) {
            }
            retriever.setDataSource(this, uri)
            return
        }
        val file = File(path.removePrefix("file://"))
        if (file.exists()) {
            retriever.setDataSource(file.absolutePath)
        } else {
            retriever.setDataSource(this, Uri.parse(path))
        }
    }

    private fun setExtractorDataSource(extractor: MediaExtractor, path: String) {
        if (path.startsWith("content:") || path.startsWith("android.resource:")) {
            val uri = Uri.parse(path)
            try {
                contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                    extractor.setDataSource(pfd.fileDescriptor)
                    return
                }
            } catch (_: Exception) {
            }
            extractor.setDataSource(this, uri, null)
            return
        }
        val file = File(path.removePrefix("file://"))
        if (file.exists()) {
            extractor.setDataSource(file.absolutePath)
        } else {
            extractor.setDataSource(this, Uri.parse(path), null)
        }
    }

    private fun queryOpenableSize(uri: Uri): Long {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val i = c.getColumnIndex(OpenableColumns.SIZE)
                if (i >= 0 && !c.isNull(i)) return c.getLong(i)
            }
        }
        return 0L
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return c.getString(idx)
            }
        }
        return uri.lastPathSegment
    }

    private fun startPlaybackService(
        action: String,
        title: String,
        artist: String,
        playing: Boolean,
        positionMs: Int,
        durationMs: Int
    ) {
        val intent = Intent(this, PlaybackService::class.java).apply {
            this.action = action
            putExtra("title", title)
            putExtra("artist", artist)
            putExtra("playing", playing)
            putExtra("positionMs", positionMs)
            putExtra("durationMs", durationMs)
        }
        try {
            if (PlaybackService.live()) {
                startService(intent)
            } else if (Build.VERSION.SDK_INT >= 26) {
                PlaybackService.starting = true
                try {
                    startForegroundService(intent)
                } catch (t: Throwable) {
                    PlaybackService.starting = false
                    startService(intent)
                }
            } else {
                startService(intent)
            }
        } catch (t: Throwable) {
            PlaybackService.starting = false
            try {
                startService(intent)
            } catch (t2: Throwable) {
                NativeCrashLog.write(this, "playback service: ${t2.message}\n${Log.getStackTraceString(t2)}")
            }
        }
    }

    private fun stopPlaybackService() {
        val stop = Intent(this, PlaybackService::class.java).setAction(PlaybackService.ACTION_STOP)
        try {
            if (PlaybackService.live()) {
                startService(stop)
            } else {
                stopService(Intent(this, PlaybackService::class.java))
            }
        } catch (_: Throwable) {
            try {
                stopService(Intent(this, PlaybackService::class.java))
            } catch (_: Throwable) {
            }
        }
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                eventSink?.success(payload)
            } catch (_: Throwable) {
            }
        }
    }

    private fun enterPipNow() {
        if (!isPlaying) return
        if (Build.VERSION.SDK_INT >= 26 && !isInPictureInPictureMode) {
            enterPictureInPictureMode(pipParams())
        }
    }

    @androidx.annotation.RequiresApi(26)
    private fun pipParams(): PictureInPictureParams =
        PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
            .setActions(
                listOf(
                    pipButton(1, "prev", "Previous", android.R.drawable.ic_media_previous),
                    if (isPlaying) pipButton(2, "pause", "Pause", android.R.drawable.ic_media_pause)
                    else pipButton(3, "play", "Play", android.R.drawable.ic_media_play),
                    pipButton(4, "next", "Next", android.R.drawable.ic_media_next)
                )
            )
            .build()

    @androidx.annotation.RequiresApi(26)
    private fun pipButton(code: Int, command: String, label: String, icon: Int): RemoteAction {
        val tap = PendingIntent.getBroadcast(
            this,
            code,
            Intent(pipAction).setPackage(packageName).putExtra("command", command),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return RemoteAction(Icon.createWithResource(this, icon), label, label, tap)
    }

    private fun refreshPipActions() {
        if (Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode) setPictureInPictureParams(pipParams())
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        emit(mapOf("type" to "pip", "on" to isInPictureInPictureMode))
    }

    open override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (wantPip && isPlaying && Build.VERSION.SDK_INT >= 26) {
            enterPipNow()
        }
    }

    private fun listVolumes(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val sm = getSystemService(STORAGE_SERVICE) as StorageManager
        for (volume in sm.storageVolumes) {
            val path = volumePath(volume)
            val map = HashMap<String, Any?>()
            map["path"] = path
            map["description"] = volume.getDescription(this)
            map["isPrimary"] = volume.isPrimary
            map["isRemovable"] = volume.isRemovable
            map["state"] = volume.state
            map["isSd"] = volume.isRemovable && path?.contains("usb", true) != true
            map["isUsb"] = path?.contains("usb", true) == true ||
                volume.getDescription(this).contains("usb", true) ||
                volume.getDescription(this).contains("otg", true)
            out.add(map)
        }
        val ext = Environment.getExternalStorageDirectory()?.absolutePath
        if (out.none { it["path"] == ext } && ext != null) {
            out.add(
                mapOf(
                    "path" to ext,
                    "description" to "Internal storage",
                    "isPrimary" to true,
                    "isRemovable" to false,
                    "state" to "mounted",
                    "isSd" to false,
                    "isUsb" to false
                )
            )
        }
        return out
    }

    private fun volumePath(volume: android.os.storage.StorageVolume): String? {
        if (Build.VERSION.SDK_INT >= 30) {
            return volume.directory?.absolutePath
        }
        if (volume.isPrimary) {
            return Environment.getExternalStorageDirectory()?.absolutePath
        }
        val uuid = volume.uuid ?: return null
        val candidate = File("/storage/$uuid")
        return if (candidate.exists()) candidate.absolutePath else null
    }

    private fun startLibraryWatcher(volumeMaps: List<Map<String, Any?>>? = null) {
        val maps = volumeMaps ?: try {
            listVolumes()
        } catch (_: Exception) {
            emptyList()
        }
        val roots = maps.mapNotNull { (it["path"] as? String)?.takeIf { p -> p.isNotEmpty() }?.let { p -> File(p) } }
        val watcher = libraryWatcher ?: LibraryWatcher(this) {
            emitMedia("refresh")
        }.also { libraryWatcher = it }
        io.execute {
            try {
                watcher.start(roots)
            } catch (_: Exception) {
            }
        }
    }

    private val probedDurations = HashMap<String, Long>()

    private fun probeDuration(path: String, modified: Long): Long {
        val key = "$path|$modified"
        synchronized(probedDurations) { probedDurations[key]?.let { return it } }
        var d = 0L
        val r = MediaMetadataRetriever()
        try {
            setRetrieverDataSource(r, path)
            d = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        } catch (_: Throwable) {
        } finally {
            try { r.release() } catch (_: Throwable) {}
        }
        synchronized(probedDurations) { probedDurations[key] = d }
        return d
    }

    @Suppress("DEPRECATION")
    private fun listIndexedVideos(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val projection = arrayOf(
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DATA,
            MediaStore.Video.Media.SIZE,
            MediaStore.Video.Media.DATE_MODIFIED,
            MediaStore.Video.Media.DURATION,
            MediaStore.Video.Media.WIDTH,
            MediaStore.Video.Media.HEIGHT,
            MediaStore.Video.Media.MIME_TYPE
        )
        val uri = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }
        try {
            contentResolver.query(
                uri,
                projection,
                null,
                null,
                "${MediaStore.Video.Media.DATE_MODIFIED} DESC"
            )?.use { c ->
                val iId = c.getColumnIndex(MediaStore.Video.Media._ID)
                val iData = c.getColumnIndex(MediaStore.Video.Media.DATA)
                val iSize = c.getColumnIndex(MediaStore.Video.Media.SIZE)
                val iMod = c.getColumnIndex(MediaStore.Video.Media.DATE_MODIFIED)
                val iDur = c.getColumnIndex(MediaStore.Video.Media.DURATION)
                val iW = c.getColumnIndex(MediaStore.Video.Media.WIDTH)
                val iH = c.getColumnIndex(MediaStore.Video.Media.HEIGHT)
                val iMime = c.getColumnIndex(MediaStore.Video.Media.MIME_TYPE)
                while (c.moveToNext() && out.size < NativeConstants.INDEXED_CAP) {
                    val path = if (iData >= 0) c.getString(iData) else null
                    if (path.isNullOrBlank()) continue
                    val file = File(path)
                    if (!file.isFile || !isVideoFile(file)) continue
                    var size = if (iSize >= 0) c.getLong(iSize) else 0L
                    if (size <= 0) size = file.length()
                    val name = file.name
                    val modified = if (iMod >= 0) c.getLong(iMod) * 1000 else file.lastModified()
                    var durationMs = if (iDur >= 0) c.getLong(iDur) else 0L
                    if (durationMs <= 0L) durationMs = probeDuration(path, modified)
                    out.add(
                        mapOf(
                            "id" to if (iId >= 0) c.getLong(iId).toString() else path,
                            "path" to path,
                            "name" to name,
                            "size" to size,
                            "modified" to modified,
                            "durationMs" to durationMs,
                            "width" to if (iW >= 0) c.getInt(iW) else 0,
                            "height" to if (iH >= 0) c.getInt(iH) else 0,
                            "mime" to if (iMime >= 0) c.getString(iMime) else null,
                            "folder" to (file.parent ?: "")
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    private fun previewJpeg(path: String, positionMs: Long, longEdge: Int): ByteArray? {
        if (previewBoundPath != path || previewRetriever == null) bindPreview(path)
        val retriever = previewRetriever
        if (retriever != null) {
            try {
                return frameToJpeg(retriever, positionMs, longEdge)
            } catch (_: Exception) {
                bindPreview(path)
                previewRetriever?.let {
                    return try {
                        frameToJpeg(it, positionMs, longEdge)
                    } catch (_: Exception) {
                        null
                    }
                }
            }
        }
        return null
    }

    private var previewScaledOk = true

    private fun frameToJpeg(retriever: MediaMetadataRetriever, positionMs: Long, longEdge: Int): ByteArray? {
        val us = positionMs * 1000
        val option = MediaMetadataRetriever.OPTION_PREVIOUS_SYNC
        val edge = longEdge.coerceIn(120, 720)
        var vw = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
        var vh = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
        val rot = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        if (rot == 90 || rot == 270) { val t = vw; vw = vh; vh = t }
        val ar = if (vw > 0 && vh > 0) vw.toFloat() / vh else 16f / 9f
        val dw = if (ar >= 1f) edge else (edge * ar).toInt().coerceAtLeast(1)
        val dh = if (ar >= 1f) (edge / ar).toInt().coerceAtLeast(1) else edge

        var bmp: Bitmap? = null
        if (Build.VERSION.SDK_INT >= 27 && previewScaledOk) {
            bmp = retriever.getScaledFrameAtTime(us, option, dw, dh)
                ?: retriever.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST, dw, dh)
            if (bmp != null) {
                val got = bmp.width.toFloat() / bmp.height
                val want = dw.toFloat() / dh
                if (Math.abs(got / want - 1f) > 0.06f) {
                    previewScaledOk = false
                    bmp.recycle()
                    bmp = null
                }
            }
        }
        if (bmp == null) {
            val full = retriever.getFrameAtTime(us, option) ?: retriever.frameAtTime
            if (full != null) {
                val sc = edge.toFloat() / maxOf(full.width, full.height)
                bmp = if (sc < 1f) {
                    val scaled = Bitmap.createScaledBitmap(
                        full,
                        (full.width * sc).toInt().coerceAtLeast(1),
                        (full.height * sc).toInt().coerceAtLeast(1),
                        true
                    )
                    if (scaled !== full) full.recycle()
                    scaled
                } else {
                    full
                }
            }
        }
        if (bmp == null) return null
        val out = java.io.ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
        bmp.recycle()
        return out.toByteArray()
    }

    private fun saveImageBytes(bytes: ByteArray, title: String, ext: String, mime: String): String? {
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val safe = title.replace(Regex("[^A-Za-z0-9._-]"), "_").take(40)
        val name = "VID_${stamp}_$safe.$ext"
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, mime)
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_DCIM + "/Screenshots")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return writeLegacyBytes(bytes, name, mime)
            return try {
                contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                    ?: return writeLegacyBytes(bytes, name, mime)
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                uri.toString()
            } catch (_: Exception) {
                writeLegacyBytes(bytes, name, mime)
            }
        }
        return writeLegacyBytes(bytes, name, mime)
    }

    private fun writeLegacyBytes(bytes: ByteArray, name: String, mime: String): String? {
        return try {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM), "Screenshots")
            if (!dir.exists()) dir.mkdirs()
            val file = File(dir, name)
            FileOutputStream(file).use { it.write(bytes) }
            MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf(mime), null)
            file.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun isPickerIntent(): Boolean {
        val action = intent?.action ?: return false
        return action == Intent.ACTION_GET_CONTENT || action == Intent.ACTION_PICK
    }

    private fun cancelPick() {
        if (!isPickerIntent()) return
        setResult(Activity.RESULT_CANCELED)
        finish()
    }

    private fun finishPick(path: String?, paths: List<String>?): Boolean {
        if (!isPickerIntent()) return false
        val files = ArrayList<File>()
        if (!paths.isNullOrEmpty()) {
            for (p in paths) {
                if (p.isNotBlank()) files.add(File(p))
            }
        } else if (!path.isNullOrBlank()) {
            files.add(File(path))
        }
        val existing = files.filter { it.exists() && it.isFile }
        if (existing.isEmpty()) return false
        val uris = existing.mapNotNull { shareUri(it) }
        if (uris.isEmpty()) return false
        val mime = mimeOfFile(existing.first())
        val reply = Intent()
        if (uris.size == 1) {
            reply.setDataAndType(uris[0], mime)
        } else {
            reply.type = "video/*"
            val clip = ClipData(ClipDescription("videos", arrayOf("video/*")), ClipData.Item(uris[0]))
            for (i in 1 until uris.size) clip.addItem(ClipData.Item(uris[i]))
            reply.clipData = clip
        }
        reply.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
        )
        val pkg = callingPackage
        if (pkg != null) {
            for (uri in uris) {
                try {
                    grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: Exception) {
                }
            }
        }
        setResult(Activity.RESULT_OK, reply)
        finish()
        return true
    }

    /** Returns "started", "permission" (unknown-sources screen opened) or "failed".
     *  F-Droid builds never request the package-installer / unknown-apps permission. */
    private fun installApk(path: String?): String {
        if (path == null) return "failed"
        if (BuildConfig.isFdroid) return "failed"
        return try {
            val dir = File(cacheDir, "updates").canonicalFile
            val file = File(path).canonicalFile
            if (!file.path.startsWith(dir.path + File.separator) || !file.isFile) return "failed"
            if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).setData(Uri.parse("package:$packageName")))
                return "permission"
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            )
            "started"
        } catch (_: Throwable) {
            "failed"
        }
    }

    /** Share files via FileProvider URIs — no copy into cache. */
    private fun sharePaths(paths: List<String>): Boolean {
        val existing = paths.map { File(it) }.filter { it.exists() && it.isFile }
        if (existing.isEmpty()) return false
        val uris = ArrayList<android.net.Uri>()
        for (f in existing) {
            val u = shareUri(f) ?: continue
            uris.add(u)
        }
        if (uris.isEmpty()) return false
        return try {
            val intent = if (uris.size == 1) {
                val mime = mimeOfFile(existing.first())
                Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uris[0])
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    clipData = android.content.ClipData.newUri(contentResolver, existing.first().name, uris[0])
                }
            } else {
                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                    type = "*/*"
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val clip = android.content.ClipData.newUri(contentResolver, "files", uris[0])
                    for (i in 1 until uris.size) clip.addItem(android.content.ClipData.Item(uris[i]))
                    clipData = clip
                }
            }
            startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Opens any file in another app (chooser). Returns false if the file is missing or no app can open it. */
    @Suppress("DEPRECATION")
    private fun openFolderAccess(path: String?): Boolean {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        )
        folderDocumentId(path)?.let {
            intent.putExtra(
                android.provider.DocumentsContract.EXTRA_INITIAL_URI,
                android.provider.DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", it)
            )
        }
        return try {
            startActivityForResult(intent, reqFolderAccess)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun folderDocumentId(path: String?): String? {
        if (path.isNullOrEmpty()) return null
        val primary = Environment.getExternalStorageDirectory().absolutePath
        if (path == primary || path.startsWith("$primary/")) {
            return "primary:" + path.removePrefix(primary).trimStart('/')
        }
        val m = Regex("^/storage/([^/]+)(?:/(.*))?$").find(path) ?: return null
        return m.groupValues[1] + ":" + m.groupValues[2]
    }

    private fun shareUri(file: File): Uri? {
        return try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (_: Exception) {
            mediaUriForPath(file.absolutePath) ?: try {
                Uri.fromFile(file)
            } catch (_: Exception) {
                null
            }
        }
    }

    private fun mimeOfFile(file: File): String {
        val ext = file.extension.lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "video/*"
    }

    companion object {
        var eventsSink: EventChannel.EventSink? = null
        private val mediaSinks = CopyOnWriteArrayList<EventChannel.EventSink>()
        private val emitHandler = Handler(Looper.getMainLooper())
        @Volatile
        var ownerSink: EventChannel.EventSink? = null

        fun addMediaSink(sink: EventChannel.EventSink) {
            if (!mediaSinks.contains(sink)) mediaSinks.add(sink)
            eventsSink = sink
        }

        fun removeMediaSink(sink: EventChannel.EventSink) {
            mediaSinks.remove(sink)
            if (eventsSink === sink) eventsSink = mediaSinks.lastOrNull()
            if (ownerSink === sink) ownerSink = mediaSinks.lastOrNull()
        }

        fun claimPlayback(sink: EventChannel.EventSink?) {
            ownerSink = sink
            if (sink != null) pauseOthers(sink)
        }

        fun pauseOthers(except: EventChannel.EventSink?) {
            val payload = hashMapOf<String, Any?>("type" to "media", "action" to "pause")
            val send = Runnable {
                for (s in mediaSinks) {
                    if (s === except) continue
                    try {
                        s.success(payload)
                    } catch (_: Throwable) {
                    }
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) send.run() else emitHandler.post(send)
        }

        fun emitMedia(action: String, extra: Map<String, Any?> = emptyMap()) {
            val payload = HashMap<String, Any?>(extra.size + 2)
            payload["type"] = "media"
            payload["action"] = action
            payload.putAll(extra)
            val send = Runnable {
                val targets: List<EventChannel.EventSink> = when {
                    action == "refresh" || action == "pause" -> mediaSinks.toList()
                    ownerSink != null -> listOf(ownerSink!!)
                    else -> mediaSinks.toList()
                }
                for (s in targets) {
                    try {
                        s.success(payload)
                    } catch (_: Throwable) {
                    }
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) send.run() else emitHandler.post(send)
        }

        fun isVideoFile(f: File): Boolean {
            if (!f.isFile || f.length() <= 0L) return false
            val name = f.name.lowercase()
            if (name.endsWith(".d.ts")) return false
            val ext = f.extension.lowercase()
            if (ext == "ts") return isMpegTs(f)
            if (ext in NativeConstants.SKIP_EXT) return false
            if (isPlainText(f)) return false
            if (ext in NativeConstants.VIDEO_EXT) return true
            if (isNonVideoMagic(f)) return false
            if (hasVideoMagic(f)) return true
            if (f.length() < 8192L) return false
            return hasVideoTrack(f)
        }

        private fun isMpegTs(f: File): Boolean {
            if (f.length() < 188) return false
            return try {
                f.inputStream().use { it.read() == 0x47 }
            } catch (_: Exception) {
                false
            }
        }

        private fun isPlainText(f: File): Boolean {
            return try {
                f.inputStream().use { ins ->
                    val b = ByteArray(512)
                    val n = ins.read(b)
                    if (n <= 0) return false
                    bytesArePlainText(b, n)
                }
            } catch (_: Exception) {
                false
            }
        }

        private fun bytesArePlainText(b: ByteArray, n: Int): Boolean {
            if (n <= 0) return false
            val b0 = b[0].toInt() and 0xFF
            val b1 = if (n > 1) b[1].toInt() and 0xFF else 0
            if (n >= 2 && ((b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF))) return true
            var i = 0
            if (n >= 3 && b0 == 0xEF && b1 == 0xBB && (b[2].toInt() and 0xFF) == 0xBF) {
                i = 3
                if (i >= n) return true
            }
            var nul = 0
            var ctrl = 0
            var text = 0
            var high = 0
            var j = i
            while (j < n) {
                val u = b[j].toInt() and 0xFF
                when {
                    u == 0 -> nul++
                    u == 0x09 || u == 0x0A || u == 0x0D -> text++
                    u in 0x20..0x7E -> text++
                    u < 0x20 || u == 0x7F -> ctrl++
                    else -> high++
                }
                j++
            }
            val len = n - i
            if (len <= 0) return true
            if (nul > 0) return nul * 5 >= len * 2 && text * 5 >= len * 2
            if (ctrl * 20 > len) return false
            if (text * 100 >= len * 85) return true
            return ctrl == 0 && high > 0 && text + high == len && utf8LooksValid(b, i, n)
        }

        private fun utf8LooksValid(b: ByteArray, start: Int, n: Int): Boolean {
            var i = start
            while (i < n) {
                val c = b[i].toInt() and 0xFF
                val need = when {
                    c < 0x80 -> 0
                    c in 0xC2..0xDF -> 1
                    c in 0xE0..0xEF -> 2
                    c in 0xF0..0xF4 -> 3
                    else -> return false
                }
                if (i + need >= n) return true
                var k = 1
                while (k <= need) {
                    if (b[i + k].toInt() and 0xC0 != 0x80) return false
                    k++
                }
                i += 1 + need
            }
            return true
        }

        private fun isNonVideoMagic(f: File): Boolean {
            return try {
                f.inputStream().use { ins ->
                    val b = ByteArray(12)
                    val n = ins.read(b)
                    if (n < 3) return true
                    if (b[0] == 0xFF.toByte() && b[1] == 0xD8.toByte() && b[2] == 0xFF.toByte()) return true
                    if (n >= 8 && b[0] == 0x89.toByte() && b[1] == 0x50.toByte() && b[2] == 0x4E.toByte() && b[3] == 0x47.toByte()) return true
                    if (b[0] == 0x47.toByte() && b[1] == 0x49.toByte() && b[2] == 0x46.toByte()) return true
                    if (n >= 4 && b[0] == 0x25.toByte() && b[1] == 0x50.toByte() && b[2] == 0x44.toByte() && b[3] == 0x46.toByte()) return true
                    if (n >= 4 && b[0] == 0x50.toByte() && b[1] == 0x4B.toByte() && b[2] == 0x03.toByte() && b[3] == 0x04.toByte()) return true
                    if (n >= 4 && b[0] == 0x7F.toByte() && b[1] == 0x45.toByte() && b[2] == 0x4C.toByte() && b[3] == 0x46.toByte()) return true
                    if (n >= 12 && b[0] == 0x52.toByte() && b[1] == 0x49.toByte() && b[2] == 0x46.toByte() && b[3] == 0x46.toByte()) {
                        val kind = String(b, 8, 4, Charsets.US_ASCII)
                        if (kind == "WAVE" || kind == "WEBP") return true
                    }
                    if (n >= 3 && b[0] == 0x49.toByte() && b[1] == 0x44.toByte() && b[2] == 0x33.toByte()) return true
                    if (n >= 4 && b[0] == 0x66.toByte() && b[1] == 0x4C.toByte() && b[2] == 0x61.toByte() && b[3] == 0x43.toByte()) return true
                    if (n >= 4 && b[0] == 0x4F.toByte() && b[1] == 0x67.toByte() && b[2] == 0x67.toByte() && b[3] == 0x53.toByte()) return true
                    false
                }
            } catch (_: Exception) {
                false
            }
        }

        private fun hasVideoMagic(f: File): Boolean {
            return try {
                f.inputStream().use { ins ->
                    val b = ByteArray(16)
                    val n = ins.read(b)
                    if (n < 4) return false
                    if (n >= 8 && b[4] == 0x66.toByte() && b[5] == 0x74.toByte() && b[6] == 0x79.toByte() && b[7] == 0x70.toByte()) return true
                    if (b[0] == 0x1A.toByte() && b[1] == 0x45.toByte() && b[2] == 0xDF.toByte() && b[3] == 0xA3.toByte()) return true
                    if (n >= 12 && b[0] == 0x52.toByte() && b[1] == 0x49.toByte() && b[2] == 0x46.toByte() && b[3] == 0x46.toByte()) {
                        val kind = String(b, 8, 4, Charsets.US_ASCII)
                        if (kind == "AVI " || kind == "AVIX") return true
                    }
                    if (b[0] == 0x46.toByte() && b[1] == 0x4C.toByte() && b[2] == 0x56.toByte()) return true
                    if (b[0] == 0.toByte() && b[1] == 0.toByte() && b[2] == 1.toByte() &&
                        (b[3] == 0xBA.toByte() || b[3] == 0xB3.toByte())) return true
                    if (n >= 8 && b[0] == 0x30.toByte() && b[1] == 0x26.toByte() && b[2] == 0xB2.toByte() && b[3] == 0x75.toByte()) return true
                    if (b[0] == 0x47.toByte() && f.length() >= 188L) return isMpegTs(f)
                    false
                }
            } catch (_: Exception) {
                false
            }
        }

        private fun hasVideoTrack(f: File): Boolean {
            val extractor = MediaExtractor()
            return try {
                extractor.setDataSource(f.absolutePath)
                for (i in 0 until extractor.trackCount) {
                    val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
                    if (mime.startsWith("video/")) return true
                }
                false
            } catch (_: Exception) {
                false
            } finally {
                try {
                    extractor.release()
                } catch (_: Exception) {
                }
            }
        }
    }

    private val transferNotifId = 77
    private val transferChannel = "transfer_progress"

    private fun ensureTransferChannel() {
        if (android.os.Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(android.app.NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(transferChannel) != null) return
        val ch = android.app.NotificationChannel(
            transferChannel,
            "File transfer",
            android.app.NotificationManager.IMPORTANCE_LOW
        )
        ch.description = "Copy, move and delete progress"
        nm.createNotificationChannel(ch)
    }

    private fun showTransferNotification(title: String, text: String, progress: Int, max: Int) {
        ensureTransferChannel()
        val open = android.content.Intent(this, MainActivity::class.java).apply {
            flags = android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP or android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("reveal_transfer", true)
        }
        val pi = android.app.PendingIntent.getActivity(
            this, 0, open,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val cancelIntent = android.content.Intent(this, MainActivity::class.java).apply {
            action = "com.mounsokdara.video_player.TRANSFER_CANCEL"
        }
        val cancelPi = android.app.PendingIntent.getActivity(
            this, 1, cancelIntent,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val n = androidx.core.app.NotificationCompat.Builder(this, transferChannel)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(max.coerceAtLeast(1), progress.coerceIn(0, max.coerceAtLeast(1)), max <= 0)
            .setContentIntent(pi)
            .addAction(0, "Cancel", cancelPi)
            .setCategory(androidx.core.app.NotificationCompat.CATEGORY_PROGRESS)
            .build()
        val nm = getSystemService(android.app.NotificationManager::class.java)
        nm?.notify(transferNotifId, n)
    }

    private fun cancelTransferNotification() {
        val nm = getSystemService(android.app.NotificationManager::class.java)
        nm?.cancel(transferNotifId)
    }

}
