package com.beavercosmos.paperden

import android.content.Context
import android.os.storage.StorageManager
import java.io.File

/** Finds every PDF and Word file on the phone and on a memory card. */
object PdfFinder {
    private val endings = setOf("pdf", "docx", "docm", "doc")

    fun find(context: Context): List<Map<String, Any>> {
        val roots = context.getSystemService(StorageManager::class.java)
            .storageVolumes.mapNotNull { it.directory }
        val found = ArrayList<Map<String, Any>>()
        val open = ArrayDeque<File>()
        for (root in roots) {
            open.addLast(root)
            while (open.isNotEmpty()) {
                val entries = open.removeLast().listFiles() ?: continue
                for (entry in entries) {
                    if (entry.isDirectory) {
                        if (isWorthOpening(entry, root)) open.addLast(entry)
                    } else if (entry.extension.lowercase() in endings && !entry.name.startsWith("~$") && entry.length() > 0) {
                        found.add(describe(entry))
                    }
                }
            }
        }
        return found
    }

    /** Android keeps other apps' private folders closed, and hidden folders hold caches. */
    private fun isWorthOpening(folder: File, root: File): Boolean {
        if (folder.name.startsWith(".")) return false
        val inside = folder.path.removePrefix(root.path)
        return inside != "/Android/data" && inside != "/Android/obb"
    }

    fun describe(file: File, name: String = file.name): Map<String, Any> = mapOf(
        "path" to file.path,
        "name" to name,
        "size" to file.length(),
        "modified" to file.lastModified(),
        "place" to placeOf(file.path),
    )

    private fun placeOf(path: String): String = when {
        "WhatsApp Business" in path -> "WhatsApp Business"
        "WhatsApp" in path -> "WhatsApp"
        "Telegram" in path -> "Telegram"
        "/Download/Paperden/Scans/" in path -> "Scans"
        "/Download/Paperden/" in path -> "Made in Paperden"
        "/Download/" in path -> "Downloads"
        "/files/opened/" in path -> "Opened from another app"
        else -> File(path).parentFile?.name ?: ""
    }
}
