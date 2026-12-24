package app.inkwell.viewer

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

/**
 * Hands Markdown files to the Dart side over the `app.inkwell.viewer/files`
 * channel: the file this activity was opened with ("Open with" or "Share"),
 * files opened while it's already running, files picked from the system
 * picker, and files opened before.
 *
 * A file arrives as a map of `name` plus either `bytes` (decoded in Dart) or
 * `error` (`too_large` or `unreadable`), and `superseded` when a newer load
 * started first. Unless it's shared text it also has its `uri`. Reading
 * happens off the main thread: a OneDrive file may have to download first.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingPick: MethodChannel.Result? = null
    private var launchIntentHandled = false
    private var latestLoad = 0 // Only touched on the main thread.

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialFile" -> {
                        val source = if (launchIntentHandled) null else sourceOf(intent)
                        launchIntentHandled = true
                        if (source == null) result.success(null) else load(source) { file -> result.success(file) }
                    }
                    "pickFile" -> pick(result)
                    "openFile" -> {
                        val source = call.arguments<String>()?.let { uri -> fileSource(Uri.parse(uri)) }
                        if (source == null) result.success(null) else load(source) { file -> result.success(file) }
                    }
                    "keepFile" -> result.success(call.arguments<String>()?.let { uri -> keepAccess(Uri.parse(uri)) } ?: false)
                    "forgetFile" -> {
                        call.arguments<String>()?.let { uri -> releaseAccess(Uri.parse(uri)) }
                        result.success(null)
                    }
                    "storageFolder" -> result.success(noBackupFilesDir.path)
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val source = sourceOf(intent) ?: return
        channel?.invokeMethod("fileLoading", null)
        load(source) { file -> channel?.invokeMethod("fileOpened", file) }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "The file picker is already open.", null)
            return
        }
        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            // Many providers label .md files application/octet-stream.
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("text/*", "application/octet-stream"))
        }
        try {
            startActivityForResult(picker, PICK_FILE)
            pendingPick = result
        } catch (e: ActivityNotFoundException) {
            result.error("no_picker", "No file picker is available.", e.message)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_FILE) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        channel?.invokeMethod("fileLoading", null)
        load(Source.File(uri)) { file -> result.success(file) }
    }

    private sealed interface Source {
        data class File(val uri: Uri) : Source
        data class Text(val name: String, val text: String) : Source
    }

    private fun sourceOf(intent: Intent?): Source? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.data?.let { fileSource(it) }
            Intent.ACTION_SEND -> sharedStream(intent)?.let { fileSource(it) }
                ?: intent.getStringExtra(Intent.EXTRA_TEXT)?.let {
                    Source.Text(intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: "Shared text", it)
                }
            else -> null
        }
    }

    /**
     * Only content:// links. The intent filters ask for those, but another
     * app can name this activity directly and pass file:///data/data/... ,
     * which openInputStream would read with this app's own permissions.
     */
    private fun fileSource(uri: Uri): Source? =
        if (uri.scheme == ContentResolver.SCHEME_CONTENT) Source.File(uri) else null

    private fun sharedStream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            legacySharedStream(intent)
        }

    @Suppress("DEPRECATION")
    private fun legacySharedStream(intent: Intent): Uri? = intent.getParcelableExtra(Intent.EXTRA_STREAM)

    /**
     * Reads [source] off the main thread. If another load starts before this
     * one finishes (a slow OneDrive file, then a local one), this one's
     * result is marked `superseded` and Dart ignores it. It's still
     * delivered, so a pending picker result never hangs.
     */
    private fun load(source: Source, done: (Map<String, Any?>) -> Unit) {
        val id = ++latestLoad
        thread(name = "inkwell-read") {
            val file = when (source) {
                is Source.File -> read(source.uri) + ("uri" to source.uri.toString())
                is Source.Text -> mapOf("name" to source.name, "bytes" to source.text.toByteArray(Charsets.UTF_8))
            }
            runOnUiThread { done(file + ("superseded" to (id != latestLoad))) }
        }
    }

    private fun read(uri: Uri): Map<String, Any?> {
        val name = displayName(uri)
        return try {
            val stream = contentResolver.openInputStream(uri)
                ?: return mapOf("name" to name, "error" to "unreadable")
            stream.use {
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = it.read(buffer)
                    if (n < 0) break
                    if (out.size() + n > MAX_BYTES) return mapOf("name" to name, "error" to "too_large")
                    out.write(buffer, 0, n)
                }
                mapOf("name" to name, "bytes" to out.toByteArray())
            }
        } catch (e: Exception) {
            // SecurityException (permission gone), FileNotFoundException, IOException.
            mapOf("name" to name, "error" to "unreadable", "detail" to e.message)
        }
    }

    /**
     * Asks to keep read access to [uri] after a restart, and returns whether
     * that worked. It does for picked files. Files opened from another app
     * seldom allow it, and throw a SecurityException.
     */
    private fun keepAccess(uri: Uri): Boolean =
        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            true
        } catch (e: Exception) {
            contentResolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }
        }

    private fun releaseAccess(uri: Uri) {
        try {
            contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (e: SecurityException) {
            // There was none left to give up.
        }
    }

    private fun displayName(uri: Uri): String {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (column >= 0 && cursor.moveToFirst()) {
                    cursor.getString(column)?.let { return it }
                }
            }
        } catch (e: Exception) {
            // Fall back to the last part of the link below.
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "Untitled"
    }

    private companion object {
        const val CHANNEL = "app.inkwell.viewer/files"
        const val PICK_FILE = 4201
        const val MAX_BYTES = 5 * 1024 * 1024
    }
}
