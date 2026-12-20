package dev.trenta.termremote.data

import dev.trenta.termremote.protocol.ProtocolException
import dev.trenta.termremote.protocol.array
import dev.trenta.termremote.protocol.asObject
import dev.trenta.termremote.protocol.asString
import dev.trenta.termremote.protocol.bool
import dev.trenta.termremote.protocol.int
import dev.trenta.termremote.protocol.string
import kotlinx.serialization.json.JsonElement
import java.net.URLEncoder

/** Reads a conversation's project through the Bridge's fixed, path-scoped routes. */
class ProjectReader(
    private val call: suspend (method: String, path: String, query: Map<String, String>, body: ByteArray?) -> JsonElement,
) {
    suspend fun changes(sessionID: String): List<ProjectChange> {
        val value = call("GET", "/v2/sessions/${segment(sessionID)}/changes", emptyMap(), null)
        val object_ = value.asObject() ?: throw ProtocolException("invalid_response", "The change list is not an object.")
        return parseChanges(object_.array("entries")?.mapNotNull { it.asString() } ?: emptyList())
    }

    suspend fun diff(sessionID: String, path: String): ProjectText = text(sessionID, "diff", path)

    suspend fun file(sessionID: String, path: String): ProjectText = text(sessionID, "file", path)

    suspend fun files(sessionID: String, path: String = ""): ProjectDirectory {
        val query = if (path.isBlank()) emptyMap() else mapOf("path" to path)
        val value = call("GET", "/v2/sessions/${segment(sessionID)}/files", query, null)
        val object_ = value.asObject() ?: throw ProtocolException("invalid_response", "The directory listing is not an object.")
        val entries = object_.array("entries")?.mapNotNull { row ->
            val obj = row.asObject() ?: return@mapNotNull null
            val name = obj.string("name") ?: return@mapNotNull null
            val entryPath = obj.string("path") ?: return@mapNotNull null
            ProjectFileEntry(
                name = name,
                path = entryPath,
                isDirectory = obj.bool("isDirectory") ?: false,
                size = obj.int("size"),
            )
        } ?: emptyList()
        return ProjectDirectory(
            path = object_.string("path") ?: path,
            entries = entries,
            truncated = object_.bool("truncated") ?: false,
        )
    }

    private suspend fun text(sessionID: String, resource: String, path: String): ProjectText {
        // An empty path means the whole repository's diff; sending it would scope to a file named "".
        val query = if (path.isBlank()) emptyMap() else mapOf("path" to path)
        val value = call("GET", "/v2/sessions/${segment(sessionID)}/$resource", query, null)
        val object_ = value.asObject() ?: throw ProtocolException("invalid_response", "The project text is not an object.")
        return ProjectText(
            path = object_.string("path") ?: path,
            text = object_.string("text") ?: "",
            truncated = object_.bool("truncated") ?: false,
        )
    }

    companion object {
        private const val STATUS_CHARACTERS = " MADRCU?!"

        private fun segment(id: String): String = URLEncoder.encode(id, "UTF-8").replace("+", "%20")

        /**
         * Splits NUL-delimited porcelain v1 rows. A rename or copy is followed by its source
         * path as the next entry, which this model drops.
         */
        private fun parseChanges(entries: List<String>): List<ProjectChange> {
            val result = mutableListOf<ProjectChange>()
            var index = 0
            while (index < entries.size) {
                val row = entries[index]
                index += 1
                if (row.length < 4 || row[2] != ' ') continue
                val status = row.substring(0, 2)
                if (!status.all { STATUS_CHARACTERS.contains(it) }) continue
                val path = row.substring(3)
                if (path.isEmpty()) continue
                // A rename/copy row is followed by its source path; the phone shows
                // "old → new" rather than dropping where the file came from.
                val source = if (status.contains('R') || status.contains('C')) {
                    entries.getOrNull(index)?.also { index += 1 }
                } else {
                    null
                }
                result += ProjectChange(path = path, status = status, added = null, removed = null, oldPath = source)
            }
            return result
        }
    }
}

data class ProjectChange(
    val path: String,
    val status: String,
    val added: Int?,
    val removed: Int?,
    /** Source path for a rename or copy. */
    val oldPath: String? = null,
)
data class ProjectText(val path: String, val text: String, val truncated: Boolean)

data class ProjectFileEntry(
    val name: String,
    val path: String,
    val isDirectory: Boolean,
    val size: Int? = null,
)

data class ProjectDirectory(
    val path: String,
    val entries: List<ProjectFileEntry>,
    val truncated: Boolean,
)
