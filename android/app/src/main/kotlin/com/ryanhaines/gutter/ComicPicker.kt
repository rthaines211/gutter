package com.ryanhaines.gutter

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * The system file picker for comics (`pickComics` on the `files` channel;
 * iOS: ComicPicker in AppDelegate.swift). Each picked file is copied into the
 * app's cache, so Dart gets a plain path and no storage permission is needed;
 * Dart deletes each copy after importing it. Answers the Flutter result
 * exactly once: the copies' paths, or an empty list on cancel.
 */
class ComicPicker(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null

    fun pick(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "A file picker is already open", null)
            return
        }
        // Any type: few file apps know .cbz, and a narrower list greys it
        // out. The import names a file that isn't a CBZ.
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        pending = result
        try {
            @Suppress("DEPRECATION") // FlutterActivity is no ComponentActivity
            activity.startActivityForResult(intent, REQUEST)
        } catch (e: ActivityNotFoundException) {
            pending = null
            result.error("no_picker", "No file picker on this device", null)
        }
    }

    /** True when the result was this picker's. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        // Null when the app was killed behind the picker: nobody is waiting.
        val result = pending ?: return true
        val clip = data?.clipData
        val uris = when {
            resultCode != Activity.RESULT_OK -> emptyList()
            clip != null -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }
        // `pending` stays set while copying, so a second pick can't clear
        // the directory under this one.
        thread(name = "comic-picker") {
            val paths = copyAll(uris)
            Handler(Looper.getMainLooper()).post {
                pending = null
                result.success(paths)
            }
        }
        return true
    }

    private fun copyAll(uris: List<Uri>): List<String> {
        val root = File(activity.cacheDir, "picked")
        root.deleteRecursively() // left over from an import that was killed
        return uris.mapIndexed { i, uri ->
            // A directory each: two picked files can share a name, and the
            // import reads the series and number from it.
            val dest = File(File(root, "$i").apply { mkdirs() }, displayName(uri))
            try {
                activity.contentResolver.openInputStream(uri)?.use { from ->
                    dest.outputStream().use { from.copyTo(it) }
                }
            } catch (e: Exception) {
                // Unreadable, or a full disk. The path still goes back, so
                // the import reports this file by name.
                dest.delete()
            }
            dest.path
        }
    }

    private fun displayName(uri: Uri): String {
        val name = try {
            activity.contentResolver
                .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (e: Exception) {
            null
        } ?: uri.lastPathSegment
        // The name comes from another app: keep only a file name.
        val clean = name?.substringAfterLast('/')?.trim()
        return if (clean.isNullOrEmpty() || clean == "." || clean == "..") "comic.cbz" else clean
    }

    private companion object {
        const val REQUEST = 0xC0B2
    }
}
