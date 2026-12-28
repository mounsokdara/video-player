package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe

import android.content.Intent
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.download.DownloadActivity
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.importmodel.ImportActivity
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.settings.SettingsActivity

class AiModelTranscribeActivity : ClassicActivity() {
    override val screenTitle: String get() = "Manage AI model"

    private val actions = ModelActions(this) { rebuild() }

    override fun build() {
        addRow("Download", "Get or remove the speech engine and AI models", chevron()) {
            startActivity(Intent(this, DownloadActivity::class.java))
        }
        addRow("Import AI model", "Add your own models from a folder or files", chevron()) {
            startActivity(Intent(this, ImportActivity::class.java))
        }
        addRow("Settings", "Default model and language", chevron()) {
            startActivity(Intent(this, SettingsActivity::class.java))
        }
        addHeader("My models")
        actions.addRows(ModelStore.installedModels(this)) { title, sub, onClick -> addRow(title, sub, chevron(), onClick) }
    }

    override fun onResume() {
        super.onResume()
        rebuild()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        actions.onActivityResult(requestCode, resultCode, data)
    }
}
