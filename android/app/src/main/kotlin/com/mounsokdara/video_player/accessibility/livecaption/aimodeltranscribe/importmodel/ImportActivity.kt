package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.importmodel

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import android.graphics.Color
import android.view.Gravity
import android.view.ViewGroup
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore

/**
 * Import custom Whisper AI model files and optional list.json into the app private
 * data directory (files/livecaption/). No external storage permission required.
 */
class ImportActivity : Activity() {
    private val reqModel = 4101
    private val reqList = 4102
    private lateinit var modelIdInput: EditText
    private lateinit var status: TextView
    private val dp: Float get() = resources.displayMetrics.density

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = "Import AI model"
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding((16 * dp).toInt(), (16 * dp).toInt(), (16 * dp).toInt(), (16 * dp).toInt())
            setBackgroundColor(Color.BLACK)
        }
        fun label(text: String, size: Float = 15f, color: Int = Color.parseColor("#B0B0B0")) =
            TextView(this).apply {
                this.text = text
                textSize = size
                setTextColor(color)
                setPadding(0, (8 * dp).toInt(), 0, (4 * dp).toInt())
            }
        fun button(text: String, onClick: () -> Unit) =
            TextView(this).apply {
                this.text = text
                textSize = 18f
                setTextColor(Color.WHITE)
                setBackgroundColor(Color.parseColor("#1E88E5"))
                gravity = Gravity.CENTER
                setPadding((12 * dp).toInt(), (14 * dp).toInt(), (12 * dp).toInt(), (14 * dp).toInt())
                isClickable = true
                isFocusable = true
                setOnClickListener { onClick() }
            }

        root.addView(label("Model id (folder name under app data)", 16f, Color.WHITE))
        modelIdInput = EditText(this).apply {
            setText("custom")
            setTextColor(Color.WHITE)
            setHintTextColor(Color.parseColor("#888888"))
            setBackgroundColor(Color.parseColor("#222222"))
            setPadding((10 * dp).toInt(), (10 * dp).toInt(), (10 * dp).toInt(), (10 * dp).toInt())
        }
        root.addView(modelIdInput, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        root.addView(label(
            "Select the model files: encoder (*.onnx), decoder (*.onnx), and tokens.txt. " +
                "They are copied into the app private folder files/livecaption/models/<id>/."
        ))
        root.addView(button("Choose model files") {
            val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
            startActivityForResult(i, reqModel)
        })

        root.addView(label(
            "Optional: import a JSON model list (list.json) with entries like " +
                "{\"models\":[{\"id\":\"base\",\"title\":\"Whisper Base\"}]}."
        ))
        root.addView(button("Choose list.json") {
            val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/json"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "*/*"))
            }
            startActivityForResult(i, reqList)
        })

        status = label("Installed models in app data:\n" + installedSummary(), 15f, Color.parseColor("#90CAF9"))
        root.addView(status)

        setContentView(ScrollView(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(root)
        })
    }

    private fun installedSummary(): String {
        val ids = ModelStore.scanInstalledIds(this)
        return if (ids.isEmpty()) "(none detected yet)" else ids.joinToString("\n") { "• $it" }
    }

    private fun displayName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (i >= 0) return c.getString(i) ?: "file"
            }
        }
        return uri.lastPathSegment ?: "file"
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (resultCode != RESULT_OK || data == null) return
        try {
            when (requestCode) {
                reqModel -> {
                    val sources = ArrayList<Pair<String, java.io.InputStream>>()
                    val clip = data.clipData
                    if (clip != null) {
                        for (i in 0 until clip.itemCount) {
                            val u = clip.getItemAt(i).uri
                            val name = displayName(u)
                            val stream = contentResolver.openInputStream(u) ?: continue
                            sources.add(name to stream)
                        }
                    } else {
                        val u = data.data ?: return
                        val stream = contentResolver.openInputStream(u) ?: return
                        sources.add(displayName(u) to stream)
                    }
                    val msg = ModelStore.importModelFiles(this, modelIdInput.text.toString(), sources)
                    Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
                    status.text = "Installed models in app data:\n" + installedSummary()
                }
                reqList -> {
                    val u = data.data ?: return
                    val stream = contentResolver.openInputStream(u) ?: return
                    val msg = ModelStore.importListJson(this, stream)
                    Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
                }
            }
        } catch (e: Exception) {
            Toast.makeText(this, e.message ?: "Import failed", Toast.LENGTH_LONG).show()
        }
    }
}
