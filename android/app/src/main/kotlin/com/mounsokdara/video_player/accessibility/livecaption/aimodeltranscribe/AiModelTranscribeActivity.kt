package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe

import android.content.Intent
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.download.DownloadActivity
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.importmodel.ImportActivity
import com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe.settings.SettingsActivity

class AiModelTranscribeActivity : ClassicActivity() {
    override val screenTitle: String get() = "Manage AI model"

    override fun build() {
        val installed = ModelStore.scanInstalledIds(this)
        val sub = if (installed.isEmpty()) {
            "None detected in app data yet"
        } else {
            "In app data: " + installed.joinToString(", ")
        }
        addRow("Download", "Get or remove the speech engine and AI models", chevron()) {
            startActivity(Intent(this, DownloadActivity::class.java))
        }
        addRow("Import AI model", "Copy custom model files or list.json into app private data", chevron()) {
            startActivity(Intent(this, ImportActivity::class.java))
        }
        addRow("Settings", "Default model and language · $sub", chevron()) {
            startActivity(Intent(this, SettingsActivity::class.java))
        }
    }
}
