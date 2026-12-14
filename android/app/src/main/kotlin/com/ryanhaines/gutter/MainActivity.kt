package com.ryanhaines.gutter

import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.os.StatFs
import android.os.storage.StorageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.loader.FlutterLoader
import io.flutter.plugin.common.MethodChannel

// iOS's other channels are skipped here: `panels` (Core ML model, not ported
// yet: Dart hides panel zoom on Android), `push` and `open_url` (personal
// build only; Dart treats a missing channel as "off").
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.comic_reader/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "freeSpace" -> result.success(freeBytes())
                    // iOS sets isExcludedFromBackup per directory; Android
                    // excludes downloads statically (res/xml/backup_rules.xml,
                    // data_extraction_rules.xml). Nothing to do at runtime.
                    "excludeFromBackup" -> result.success(null)
                    "pageSound" -> {
                        playPageSound(call.arguments as String)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private var pool: SoundPool? = null
    private var soundId = 0
    private var soundReady = false

    // One lazily loaded SoundPool stream; silent unless the ringer is normal.
    private fun playPageSound(asset: String) {
        val am = getSystemService(AudioManager::class.java)
        if (am.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        if (pool == null) {
            val p = SoundPool.Builder().setMaxStreams(1).build()
            p.setOnLoadCompleteListener { sp, id, status ->
                if (status == 0) { soundReady = true; sp.play(id, 1f, 1f, 1, 0, 1f) }
            }
            val key = FlutterLoader().getLookupKeyForAsset(asset)
            soundId = assets.openFd(key).use { p.load(it, 1) }
            pool = p
        } else if (soundReady) {
            pool?.play(soundId, 1f, 1f, 1, 0, 1f)
        }
    }

    // Free bytes on the volume holding the app's files (downloads live under
    // app_flutter/, beside filesDir). Like iOS's "important usage" capacity,
    // Android 8+ counts cache the system would clear to make room.
    private fun freeBytes(): Long? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val sm = getSystemService(StorageManager::class.java)
            sm.getAllocatableBytes(sm.getUuidForPath(filesDir))
        } else {
            StatFs(filesDir.path).availableBytes
        }
    } catch (e: Exception) {
        null
    }
}
