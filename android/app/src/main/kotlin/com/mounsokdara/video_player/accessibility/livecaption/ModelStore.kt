package com.mounsokdara.video_player.accessibility.livecaption

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean

object ModelStore {
    private const val SHERPA = "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
    private const val SHERPA_VERSION = "v1.13.8"
    private const val RUNTIME_ARCHIVE = SHERPA + SHERPA_VERSION + "/sherpa-onnx-" + SHERPA_VERSION + "-android.tar.bz2"
    private const val RUNTIME_ARCHIVE_SIZE = 46_093_321L
    private const val RUNTIME_ARCHIVE_SHA256 = "2ff63469a71cb6009aa2e3ed5f4a670f8abdcbe4bb9ffd23776afc792a6b4f44"
    private const val VAD_URL = SHERPA + "asr-models/silero_vad.onnx"
    const val RUNTIME = "runtime"

    class FileSpec(val rel: String, val url: String, val approx: Long, val entry: String? = null)
    class Item(val id: String, val title: String, val note: String, val files: List<FileSpec>) {
        val totalApprox: Long get() = files.sumOf { it.approx }
    }

    class State(val downloading: Boolean, val progress: Int, val error: String?)

    private class Cancelled : IOException("cancelled")

    private val states = ConcurrentHashMap<String, State>()
    private val cancels = ConcurrentHashMap<String, AtomicBoolean>()
    private val listeners = CopyOnWriteArrayList<Runnable>()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var lastNotify = 0L
    private var nativeLoaded = false

    fun abi(): String {
        val wanted = if (android.os.Process.is64Bit()) listOf("arm64-v8a", "x86_64") else listOf("armeabi-v7a")
        return Build.SUPPORTED_ABIS.firstOrNull { it in wanted } ?: ""
    }

    /** Speech engine first, then every model listed in the app-data catalog. */
    fun items(c: Context): List<Item> = listOf(runtime()) + catalog(c)

    fun item(c: Context, id: String): Item =
        if (id == RUNTIME) runtime()
        else catalog(c).firstOrNull { it.id == id } ?: Item(id, id, "Imported", emptyList())

    private fun runtime(): Item {
        val abi = abi()
        val files = if (abi.isEmpty()) emptyList() else listOf(
            FileSpec("runtime-$abi/libonnxruntime.so", RUNTIME_ARCHIVE, RUNTIME_ARCHIVE_SIZE, "jniLibs/$abi/libonnxruntime.so"),
            FileSpec("runtime-$abi/libsherpa-onnx-jni.so", RUNTIME_ARCHIVE, 0L, "jniLibs/$abi/libsherpa-onnx-jni.so"),
            FileSpec("silero_vad.onnx", VAD_URL, 640_000L),
        )
        return Item(RUNTIME, "Speech engine (required)", "Runs the AI on your phone", files)
    }

    fun root(c: Context) = File(c.filesDir, "livecaption")
    fun file(c: Context, rel: String) = File(root(c), rel)
    /** Model information (name, download link, description) kept in app data. */
    private fun catalogFile(c: Context) = File(root(c), "models.json")

    @Synchronized
    private fun catalogJson(c: Context): JSONObject {
        val f = catalogFile(c)
        val stored = try { JSONObject(f.readText()) } catch (_: Exception) { null }
        val bundled = JSONObject(c.assets.open("flutter_assets/assets/models.json").bufferedReader().use { it.readText() })
        if (stored != null && stored.optInt("revision") >= bundled.getInt("revision")) return stored
        // New app data or a newer bundled list: keep the models the user imported.
        val merged = bundled.getJSONArray("models")
        val old = stored?.optJSONArray("models")
        if (old != null) {
            for (i in 0 until old.length()) {
                val m = old.getJSONObject(i)
                if (m.optBoolean("imported")) merged.put(m)
            }
        }
        save(c, bundled)
        return bundled
    }

    private fun save(c: Context, json: JSONObject) {
        root(c).mkdirs()
        val tmp = File(root(c), "models.json.tmp")
        tmp.writeText(json.toString(2))
        tmp.renameTo(catalogFile(c))
    }

    private fun catalog(c: Context): List<Item> {
        val models = catalogJson(c).getJSONArray("models")
        return (0 until models.length()).map { i ->
            val m = models.getJSONObject(i)
            val id = m.getString("id")
            val link = m.optString("downloadUrl")
            val files = m.optJSONArray("files")
            Item(id, m.getString("name"), m.optString("description"), (0 until (files?.length() ?: 0)).map { j ->
                val file = files!!.getJSONObject(j)
                FileSpec("models/$id/${file.getString("name")}", link + file.getString("remote"), file.getLong("size"))
            })
        }
    }

    @Synchronized
    private fun register(c: Context, id: String) {
        val json = catalogJson(c)
        val models = json.getJSONArray("models")
        if ((0 until models.length()).any { models.getJSONObject(it).getString("id") == id }) return
        models.put(JSONObject().put("id", id).put("name", id).put("description", "Imported").put("imported", true))
        save(c, json)
    }

    /** Ready when encoder + decoder + tokens exist (int8 or full-precision names). */
    fun modelFilesPresent(dir: File): Boolean {
        if (!dir.isDirectory) return false
        fun has(vararg names: String) = names.any { File(dir, it).isFile }
        val enc = has("encoder.int8.onnx", "encoder.onnx")
        val dec = has("decoder.int8.onnx", "decoder.onnx")
        val tok = has("tokens.txt")
        return enc && dec && tok
    }

    fun isReady(c: Context, id: String): Boolean {
        if (id == RUNTIME) {
            val it = try { item(c, id) } catch (_: Exception) { return false }
            return it.files.isNotEmpty() && it.files.all { f -> file(c, f.rel).exists() }
        }
        val builtin = try { item(c, id) } catch (_: Exception) { null }
        if (builtin != null && builtin.files.isNotEmpty() && builtin.files.all { f -> file(c, f.rel).exists() }) {
            return true
        }
        return modelFilesPresent(modelDir(c, id))
    }

    fun modelDir(c: Context, id: String) = file(c, "models/$id")

    fun scanInstalledIds(c: Context): List<String> {
        val dir = file(c, "models")
        if (!dir.isDirectory) return emptyList()
        return dir.listFiles()
            ?.filter { it.isDirectory && !it.name.startsWith(".") && modelFilesPresent(it) }
            ?.map { it.name }
            ?.sorted()
            ?: emptyList()
    }

    fun allModels(c: Context): List<Item> {
        val listed = catalog(c)
        val known = listed.map { it.id }.toHashSet()
        val extra = scanInstalledIds(c).filter { it !in known }.map { Item(it, it, "Imported", emptyList()) }
        return listed + extra
    }

    fun installedModels(c: Context): List<Item> =
        allModels(c).filter { isReady(c, it.id) }

    /** One model found in a picked folder or file list: target file name to source. */
    class Found(val id: String, val files: Map<String, Uri>)

    class Source(val name: String, val uri: Uri)

    fun cleanId(name: String): String {
        val id = name.trim().replace(Regex("[^A-Za-z0-9._-]"), "_")
        return if (id.isEmpty() || id.startsWith(".") || id == RUNTIME) "model-$id".trimEnd('-', '.') else id
    }

    /** Groups the files of one folder into complete models, by the name in front of encoder/decoder/tokens. */
    fun findModels(folder: String, files: List<Source>): List<Found> {
        val groups = LinkedHashMap<String, HashMap<String, Uri>>()
        for (f in files) {
            val lower = f.name.lowercase()
            val part = when {
                lower.endsWith("tokens.txt") -> "tokens"
                !lower.endsWith(".onnx") -> continue
                "encoder" in lower -> "encoder"
                "decoder" in lower -> "decoder"
                else -> continue
            }
            val target = when {
                part == "tokens" -> "tokens.txt"
                "int8" in lower -> "$part.int8.onnx"
                else -> "$part.onnx"
            }
            val prefix = f.name.substring(0, lower.indexOf(part)).trimEnd('-', '_', '.', ' ')
            groups.getOrPut(prefix) { HashMap() }[target] = f.uri
        }
        val sharedTokens = groups[""]?.get("tokens.txt")
        return groups.mapNotNull { (prefix, parts) ->
            if (sharedTokens != null) parts.getOrPut("tokens.txt") { sharedTokens }
            for (part in listOf("encoder", "decoder")) {
                if ("$part.int8.onnx" in parts) parts.remove("$part.onnx")
                else if ("$part.onnx" !in parts) return@mapNotNull null
            }
            if ("tokens.txt" !in parts) return@mapNotNull null
            // Large models keep their weights beside the .onnx file, under the original name.
            for (f in files) {
                val lower = f.name.lowercase()
                if ((lower.endsWith(".weights") || lower.endsWith(".data")) && f.name.startsWith(prefix)) parts[f.name] = f.uri
            }
            Found(cleanId(prefix.ifEmpty { folder }), parts)
        }
    }

    fun exists(c: Context, id: String): Boolean =
        !modelDir(c, id).list().isNullOrEmpty() || (isListed(c, id) && isImported(c, id))

    fun freeId(c: Context, id: String): String =
        generateSequence(2) { it + 1 }.map { "$id-$it" }.first { !exists(c, it) }

    /** Copies into a temporary folder first, so a failed copy never breaks an installed model. */
    fun importModel(c: Context, id: String, files: Map<String, Uri>) {
        val temp = file(c, "models/.import")
        temp.deleteRecursively()
        temp.mkdirs()
        try {
            for ((name, uri) in files) {
                val input = c.contentResolver.openInputStream(uri) ?: throw IOException("Could not read $name")
                input.use { inp -> File(temp, name).outputStream().use { inp.copyTo(it) } }
            }
            val dest = modelDir(c, id)
            val old = file(c, "models/.old")
            old.deleteRecursively()
            if (dest.exists() && !dest.renameTo(old)) throw IOException("Could not replace $id")
            if (!temp.renameTo(dest)) {
                old.renameTo(dest)
                throw IOException("Could not save $id")
            }
            old.deleteRecursively()
        } finally {
            temp.deleteRecursively()
        }
        register(c, id)
        publish(id, State(false, 1000, null))
    }

    private fun entries(c: Context): List<JSONObject> {
        val models = catalogJson(c).getJSONArray("models")
        return (0 until models.length()).map { models.getJSONObject(it) }
    }

    private fun isListed(c: Context, id: String) = entries(c).any { it.getString("id") == id }

    /** Imported models can be renamed, the built-in ones keep their catalog entry. */
    fun isImported(c: Context, id: String): Boolean =
        entries(c).firstOrNull { it.getString("id") == id }?.optBoolean("imported") ?: true

    @Synchronized
    private fun unregister(c: Context, id: String) {
        val json = catalogJson(c)
        val models = json.getJSONArray("models")
        for (i in models.length() - 1 downTo 0) {
            val m = models.getJSONObject(i)
            if (m.getString("id") == id && m.optBoolean("imported")) models.remove(i)
        }
        save(c, json)
    }

    fun rename(c: Context, id: String, newId: String) {
        if (!modelDir(c, id).renameTo(modelDir(c, newId))) throw IOException("Could not rename $id")
        unregister(c, id)
        register(c, newId)
        states.remove(id)
        if (LiveCaptionPrefs.model(c) == id) LiveCaptionPrefs.setModel(c, newId)
    }

    fun sizeOf(c: Context, id: String): Long =
        modelDir(c, id).walkTopDown().filter { it.isFile }.sumOf { it.length() }

    fun state(id: String): State = states[id] ?: State(false, 0, null)

    fun addListener(r: Runnable) { listeners.addIfAbsent(r) }
    fun removeListener(r: Runnable) { listeners.remove(r) }

    private fun publish(id: String, st: State) {
        states[id] = st
        val now = System.currentTimeMillis()
        if (!st.downloading || now - lastNotify > 200) {
            lastNotify = now
            main.post { for (l in listeners) l.run() }
        }
    }

    @Synchronized
    fun loadNative(c: Context) {
        if (nativeLoaded) return
        val abi = abi()
        System.load(file(c, "runtime-$abi/libonnxruntime.so").absolutePath)
        System.load(file(c, "runtime-$abi/libsherpa-onnx-jni.so").absolutePath)
        nativeLoaded = true
    }

    fun download(ctx: Context, id: String) {
        val app = ctx.applicationContext
        if (states[id]?.downloading == true) return
        val cancel = AtomicBoolean(false)
        cancels[id] = cancel
        publish(id, State(true, 0, null))
        Thread {
            try {
                val files = item(app, id).files
                val total = files.sumOf { it.approx }.coerceAtLeast(1L)
                var base = 0L
                val unpacked = HashSet<String>()
                for (f in files) {
                    val onBytes = { got: Long ->
                        val p = ((base + got) * 1000L / total).toInt().coerceIn(0, 999)
                        publish(id, State(true, p, null))
                    }
                    if (f.entry != null) {
                        if (unpacked.add(f.url)) fetchFromArchive(app, files.filter { it.url == f.url }, cancel, onBytes)
                    } else {
                        fetch(app, f, cancel, onBytes)
                    }
                    base += f.approx
                }
                publish(id, State(false, 1000, null))
            } catch (_: Cancelled) {
                publish(id, State(false, 0, null))
            } catch (e: Throwable) {
                publish(id, State(false, 0, e.message ?: "Download failed"))
            }
        }.start()
    }

    fun cancel(id: String) {
        cancels[id]?.set(true)
    }

    fun delete(ctx: Context, id: String) {
        val app = ctx.applicationContext
        cancel(id)
        if (id != RUNTIME) {
            modelDir(app, id).deleteRecursively()
            unregister(app, id)
            publish(id, State(false, 0, null))
            return
        }
        for (f in item(app, id).files) {
            file(app, f.rel).delete()
            File(file(app, f.rel).path + ".part").delete()
        }
        val a = file(app, "runtime-${abi()}/sherpa-onnx-android.tar.bz2")
        a.delete()
        File(a.path + ".part").delete()
        publish(id, State(false, 0, null))
    }

    private fun fetchFromArchive(c: Context, specs: List<FileSpec>, cancel: AtomicBoolean, onBytes: (Long) -> Unit) {
        val missing = specs.filter { !file(c, it.rel).exists() }
        if (missing.isEmpty()) return
        val archiveSpec = FileSpec("runtime-${abi()}/sherpa-onnx-android.tar.bz2", specs.first().url, RUNTIME_ARCHIVE_SIZE)
        fetch(c, archiveSpec, cancel, onBytes)
        val archive = file(c, archiveSpec.rel)
        if (sha256(archive) != RUNTIME_ARCHIVE_SHA256) {
            archive.delete()
            throw IOException("The downloaded speech engine did not match the official file. Try again.")
        }
        val wanted = HashMap<String, File>()
        for (m in missing) wanted[m.entry!!] = file(c, m.rel)
        val got = try {
            TarBz2.extract(archive, wanted) { cancel.get() }
        } catch (e: IOException) {
            if (cancel.get()) throw Cancelled()
            throw e
        }
        if (got != wanted.size) throw IOException("The speech engine is missing a file for this phone (${abi()}).")
        for (m in missing) if (m.rel.endsWith(".so")) file(c, m.rel).setReadOnly()
        archive.delete()
    }

    private fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { inp ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = inp.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun fetch(c: Context, f: FileSpec, cancel: AtomicBoolean, onBytes: (Long) -> Unit) {
        val dest = file(c, f.rel)
        if (dest.exists()) return
        dest.parentFile?.mkdirs()
        val part = File(dest.path + ".part")
        var existing = if (part.exists()) part.length() else 0L
        val conn = URL(f.url).openConnection() as HttpURLConnection
        conn.connectTimeout = 20_000
        conn.readTimeout = 30_000
        if (existing > 0) conn.setRequestProperty("Range", "bytes=$existing-")
        conn.connect()
        val code = conn.responseCode
        if (code == 416) {
            part.renameTo(dest)
            return
        }
        if (code != 200 && code != 206) throw IOException("Download failed (HTTP $code). Check your internet connection.")
        val append = code == 206
        if (!append) existing = 0
        val remaining = conn.contentLengthLong
        val total = if (remaining > 0) existing + remaining else -1L
        var done = existing
        FileOutputStream(part, append).use { out ->
            conn.inputStream.use { inp ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    if (cancel.get()) throw Cancelled()
                    val n = inp.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    done += n
                    onBytes(done)
                }
            }
        }
        if (total > 0 && part.length() != total) throw IOException("Download interrupted. Tap to resume.")
        if (!part.renameTo(dest)) throw IOException("Could not save file")
        if (dest.name.endsWith(".so")) dest.setReadOnly()
    }
}
