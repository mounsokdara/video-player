package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.settings

import android.view.View
import android.widget.RadioButton
import com.mounsokdara.video_player.accessibility.livecaption.LiveCaptionPrefs
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.ClassicActivity

class DefaultModelActivity : ClassicActivity() {
    override val screenTitle: String get() = "Default model"

    private val radios = LinkedHashMap<String, RadioButton>()

    override fun build() {
        val current = LiveCaptionPrefs.model(this)
        val models = ModelStore.allModels(this)
        if (models.isEmpty()) {
            addRow("No models", "Download or import a model first", null) {}
            return
        }
        for (item in models) {
            val id = item.id
            val ready = ModelStore.isReady(this, id)
            val rb = RadioButton(this).apply {
                isChecked = id == current
                isClickable = false
                isFocusable = false
            }
            val sub = item.note + if (ready) "  ·  ready in app data" else "  ·  not found in app data"
            addRow(item.title, sub, rb) {
                LiveCaptionPrefs.setModel(this, id)
                for ((k, r) in radios) r.isChecked = k == id
            }
            rb.visibility = View.VISIBLE
            radios[id] = rb
        }
    }
}
