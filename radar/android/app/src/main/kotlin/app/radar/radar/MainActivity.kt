package app.radar.radar

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORIES_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "shareToStory") return@setMethodCallHandler result.notImplemented()
                val sticker = call.argument<ByteArray>("stickerImage")
                val png = sticker ?: call.argument<ByteArray>("backgroundImage")
                val appId = call.argument<String>("appId").orEmpty()
                val link = call.argument<String>("contentUrl").orEmpty()
                val colors = Pair(
                    call.argument<String>("topColor").orEmpty(),
                    call.argument<String>("bottomColor").orEmpty(),
                )
                result.success(
                    png != null && appId.isNotEmpty() &&
                        shareToStory(png, sticker != null, colors, appId, link),
                )
            }
    }

    /**
     * Intent oficial do Instagram: com.instagram.share.ADD_TO_STORY com a imagem de fundo ou,
     * como no Strava, com um sticker transparente sobre um fundo de duas cores.
     */
    private fun shareToStory(
        png: ByteArray,
        asSticker: Boolean,
        colors: Pair<String, String>,
        appId: String,
        link: String,
    ): Boolean {
        return try {
            val dir = File(cacheDir, "share_panel").apply { mkdirs() }
            val file = File(dir, "newshertz-stories.png").apply { writeBytes(png) }
            val uri = FileProvider.getUriForFile(this, "$packageName.share_panel", file)
            val intent = Intent("com.instagram.share.ADD_TO_STORY").apply {
                if (asSticker) {
                    type = "image/png"
                    putExtra("interactive_asset_uri", uri)
                    if (colors.first.isNotEmpty()) putExtra("top_background_color", colors.first)
                    if (colors.second.isNotEmpty()) {
                        putExtra("bottom_background_color", colors.second)
                    }
                } else {
                    setDataAndType(uri, "image/png")
                }
                putExtra("source_application", appId)
                if (link.isNotEmpty()) putExtra("content_url", link)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                setPackage(INSTAGRAM)
            }
            if (intent.resolveActivity(packageManager) == null) return false
            grantUriPermission(INSTAGRAM, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    private companion object {
        const val STORIES_CHANNEL = "app.radar.radar/instagram_stories"
        const val INSTAGRAM = "com.instagram.android"
    }
}
