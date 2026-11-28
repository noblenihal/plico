package live.classclass.classclass

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.speech.RecognizerIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Google's own voice input popup, for dictating a topic.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "classclass/voice")
            .setMethodCallHandler { call, result ->
                if (call.method != "recognize") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                pending?.success(null)
                pending = null
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                    call.argument<String>("locale")?.let {
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, it)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, it)
                    }
                    call.argument<String>("prompt")?.let { putExtra(RecognizerIntent.EXTRA_PROMPT, it) }
                }
                try {
                    pending = result
                    startActivityForResult(intent, VOICE_REQUEST)
                } catch (e: ActivityNotFoundException) {
                    pending = null
                    result.error("unavailable", "Google voice input isn't on this phone.", null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VOICE_REQUEST) return
        val text = if (resultCode == Activity.RESULT_OK) {
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        } else {
            null
        }
        pending?.success(text ?: "")
        pending = null
    }

    companion object {
        private const val VOICE_REQUEST = 4242
    }
}
