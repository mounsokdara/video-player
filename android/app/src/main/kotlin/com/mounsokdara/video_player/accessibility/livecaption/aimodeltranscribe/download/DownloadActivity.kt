package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.download

import android.app.AlertDialog
import android.view.View
import android.widget.ImageView
import android.widget.ProgressBar
import android.widget.TextView
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.ClassicActivity

class DownloadActivity : ClassicActivity() {
    override val screenTitle: String get() = "Download"

    private class RowViews(val sub: TextView, val bar: ProgressBar, val icon: ImageView)

    private val rows = LinkedHashMap<ModelStore.Item, RowViews>()
    private val listener = Runnable { refresh() }

    override fun build() {
        for (item in ModelStore.items(this).filter { it.id == ModelStore.RUNTIME || it.files.isNotEmpty() }) {
            val icon = ImageView(this)
            val row = addRow(item.title, item.note, icon) { onTap(item) }
            val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                visibility = View.GONE
            }
            row.extra.addView(bar)
            rows[item] = RowViews(row.sub, bar, icon)
        }
        refresh()
    }

    override fun onStart() {
        super.onStart()
        ModelStore.addListener(listener)
        refresh()
    }

    override fun onStop() {
        ModelStore.removeListener(listener)
        super.onStop()
    }

    private fun mb(item: ModelStore.Item) = "~${item.totalApprox / 1_000_000} MB"

    private fun refresh() {
        for ((item, v) in rows) {
            val st = ModelStore.state(item.id)
            val ready = ModelStore.isReady(this, item.id)
            when {
                st.downloading -> {
                    v.bar.visibility = View.VISIBLE
                    v.bar.progress = st.progress
                    v.sub.visibility = View.VISIBLE
                    v.sub.text = "Downloading ${st.progress / 10}%  \u2022  tap to pause"
                    v.icon.setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
                }
                ready -> {
                    v.bar.visibility = View.GONE
                    v.sub.visibility = View.VISIBLE
                    v.sub.text = "Downloaded  \u2022  ${mb(item)}"
                    v.icon.setImageResource(android.R.drawable.ic_menu_delete)
                }
                else -> {
                    v.bar.visibility = View.GONE
                    v.sub.visibility = View.VISIBLE
                    v.sub.text = st.error ?: "${item.note}  \u2022  ${mb(item)}"
                    v.icon.setImageResource(android.R.drawable.stat_sys_download)
                }
            }
        }
    }

    private fun onTap(item: ModelStore.Item) {
        val st = ModelStore.state(item.id)
        when {
            st.downloading -> ModelStore.cancel(item.id)
            ModelStore.isReady(this, item.id) ->
                AlertDialog.Builder(this)
                    .setTitle("Delete ${item.title}?")
                    .setMessage("You can download it again later.")
                    .setPositiveButton("Delete") { _, _ -> ModelStore.delete(this, item.id) }
                    .setNegativeButton("Cancel", null)
                    .show()
            else -> confirmDownload(item)
        }
    }

    private fun confirmDownload(item: ModelStore.Item) {
        if (item.id == ModelStore.RUNTIME) {
            askEngine(
                "Download native code?",
                "The app will download and run voice recognition code and a voice detection model from the sherpa-onnx project on GitHub. This code is not built or reviewed by F-Droid, so it bypasses F-Droid's checks. Only the engine file is checked with a SHA-256 checksum, the voice detection model is not. Please note that I didn't build this native code. This file size is taking About ${item.totalApprox / 1_000_000} MB, This can take few min to download and it's depend on your network speed"
            ) { ModelStore.download(this, item.id) }
        } else if (!ModelStore.isReady(this, ModelStore.RUNTIME) && !ModelStore.state(ModelStore.RUNTIME).downloading) {
            val engine = ModelStore.item(this, ModelStore.RUNTIME)
            askEngine(
                "Speech engine required",
                "Before you download this model, you need to install the speech engine. It runs voice recognition and voice detection on your device, using code from the sherpa-onnx project on GitHub. This code is not built or reviewed by F-Droid, so it bypasses F-Droid's checks. Only the engine file is checked with a SHA-256 checksum, the voice detection model is not. Please note that I didn't build this native code.  This file size is taking About ${engine.totalApprox / 1_000_000} MB, This can take few min to download and it's depend on your network speed",
                later = { confirmModel(item) }
            ) { ModelStore.download(this, engine.id) }
        } else {
            confirmModel(item)
        }
    }

    private fun askEngine(title: String, message: String, later: (() -> Unit)? = null, onDownload: () -> Unit) {
        // Theme.Black draws the positive button on the left, so "No" is the positive one.
        AlertDialog.Builder(this)
            .setTitle(title)
            .setMessage(message)
            .setPositiveButton("No", null)
            .setNegativeButton("Download") { _, _ -> onDownload() }
            .apply { if (later != null) setNeutralButton("Later") { _, _ -> later() } }
            .show()
    }

    private fun confirmModel(item: ModelStore.Item) {
        askDownload(item) { ModelStore.download(this, item.id) }
    }

    private fun askDownload(item: ModelStore.Item, onDownload: () -> Unit) {
        // Theme.Black draws the positive button on the left, so "No" is the positive one.
        AlertDialog.Builder(this)
            .setTitle("Download Ai Model")
            .setMessage(
                "Are you sure you sure you want to download ${item.title.removeSuffix(" (required)")} model?\n" +
                    "This model is taking arround ${item.totalApprox / 1_000_000} MB and it may take few min to download, Depend on your internet speed."
            )
            .setPositiveButton("No", null)
            .setNegativeButton("Download") { _, _ -> onDownload() }
            .show()
    }
}
