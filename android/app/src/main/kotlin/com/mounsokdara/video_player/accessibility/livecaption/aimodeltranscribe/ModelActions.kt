package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.widget.EditText
import android.widget.Toast
import com.mounsokdara.video_player.accessibility.livecaption.LiveCaptionPrefs
import com.mounsokdara.video_player.accessibility.livecaption.ModelStore

/** Everything that can be done with an installed model. */
class ModelActions(private val activity: Activity, private val onChanged: () -> Unit) {
    private val reqExport = 4103
    private var exportId: String? = null

    fun addRows(models: List<ModelStore.Item>, addRow: (String, String, () -> Unit) -> Unit) {
        if (models.isEmpty()) addRow("No models yet", "Download or import a model first") {}
        for (item in models) {
            val kind = if (ModelStore.isImported(activity, item.id)) "Imported" else "Downloaded"
            val default = if (LiveCaptionPrefs.model(activity) == item.id) "  \u2022  Default" else ""
            addRow(item.title, "$kind  \u2022  ${mb(item.id)}$default") { show(item) }
        }
    }

    private fun mb(id: String) = "${ModelStore.sizeOf(activity, id) / 1_000_000} MB"

    private fun show(item: ModelStore.Item) {
        val options = mutableListOf<Pair<String, () -> Unit>>(
            "Set as default" to {
                LiveCaptionPrefs.setModel(activity, item.id)
                onChanged()
            }
        )
        if (ModelStore.isImported(activity, item.id)) options.add("Rename" to { askName("Rename model", item.id) { rename(item.id, it) } })
        options.add("Details" to { details(item) })
        options.add("Export to folder" to {
            exportId = item.id
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), reqExport)
        })
        options.add("Delete" to { confirmDelete(item) })
        AlertDialog.Builder(activity)
            .setTitle(item.title)
            .setItems(options.map { it.first }.toTypedArray()) { _, i -> options[i].second() }
            .show()
    }

    /** Asks for a model name that is not taken yet. */
    fun askName(title: String, start: String, onCancel: () -> Unit = {}, onName: (String) -> Unit) {
        val input = EditText(activity).apply { setText(start) }
        AlertDialog.Builder(activity)
            .setTitle(title)
            .setView(input)
            .setPositiveButton("OK") { _, _ ->
                val id = ModelStore.cleanId(input.text.toString())
                if (ModelStore.exists(activity, id)) {
                    toast("\"$id\" already exists")
                    askName(title, start, onCancel, onName)
                } else {
                    onName(id)
                }
            }
            .setNegativeButton("Cancel") { _, _ -> onCancel() }
            .setOnCancelListener { onCancel() }
            .show()
    }

    private fun rename(id: String, newId: String) {
        try {
            ModelStore.rename(activity, id, newId)
        } catch (e: Exception) {
            toast(e.message ?: "Rename failed")
        }
        onChanged()
    }

    private fun details(item: ModelStore.Item) {
        val dir = ModelStore.modelDir(activity, item.id)
        val files = dir.listFiles().orEmpty().sortedBy { it.name }
            .joinToString("\n") { "${it.name}  (${it.length() / 1000} KB)" }
        AlertDialog.Builder(activity)
            .setTitle(item.title)
            .setMessage("${item.note}\n\n$files\n\n${dir.path}")
            .setPositiveButton("OK", null)
            .show()
    }

    private fun confirmDelete(item: ModelStore.Item) {
        AlertDialog.Builder(activity)
            .setTitle("Delete ${item.title}?")
            .setMessage("Its files are removed from the app.")
            .setPositiveButton("Delete") { _, _ ->
                ModelStore.delete(activity, item.id)
                onChanged()
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val id = exportId ?: return
        if (requestCode != reqExport) return
        exportId = null
        val tree = data?.data ?: return
        if (resultCode == Activity.RESULT_OK) runBusy("Exporting $id", { export(id, tree) }) { toast("Exported $id") }
    }

    private fun export(id: String, tree: Uri) {
        val resolver = activity.contentResolver
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val folder = DocumentsContract.createDocument(resolver, root, DocumentsContract.Document.MIME_TYPE_DIR, id)
            ?: error("Could not create the folder")
        for (file in ModelStore.modelDir(activity, id).listFiles().orEmpty()) {
            val out = DocumentsContract.createDocument(resolver, folder, "application/octet-stream", file.name)
                ?: error("Could not create ${file.name}")
            val stream = resolver.openOutputStream(out) ?: error("Could not write ${file.name}")
            stream.use { o -> file.inputStream().use { it.copyTo(o) } }
        }
    }

    /** Runs [work] off the main thread behind a wait dialog. */
    fun runBusy(title: String, work: () -> Unit, done: () -> Unit) {
        val wait = AlertDialog.Builder(activity)
            .setTitle(title)
            .setMessage("Please wait...")
            .setCancelable(false)
            .show()
        Thread {
            val error = try {
                work()
                null
            } catch (e: Exception) {
                e.message ?: "Failed"
            }
            activity.runOnUiThread {
                if (activity.isDestroyed) return@runOnUiThread
                wait.dismiss()
                if (error != null) toast(error)
                if (error == null) done()
                onChanged()
            }
        }.start()
    }

    fun toast(message: String) = Toast.makeText(activity, message, Toast.LENGTH_LONG).show()
}
