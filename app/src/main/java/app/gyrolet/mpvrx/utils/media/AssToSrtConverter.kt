/*
 * Bemo View - ASS/SSA sidecar fallback.
 *
 * Sidecar .ass files do not reach the screen through mpv's sub-add on every device/format, while
 * an identical ASS track inside a container renders fine. Converting a sidecar to plain SRT text
 * keeps the subtitle visible; ASS inside the container is untouched and keeps full styling.
 */
package app.gyrolet.mpvrx.utils.media

import java.io.File
import java.util.Locale

object AssToSrtConverter {
  private val dialogueLine = Regex("""^\s*Dialogue\s*:\s*(.*)$""", RegexOption.IGNORE_CASE)
  private val assTime = Regex("""^(\d{1,2}):(\d{2}):(\d{2})[.,](\d{1,3})$""")
  private val overrideTags = Regex("""\{[^}]*}""")

  /** Returns SRT text for [content], or null when it holds no dialogue lines. */
  fun convert(content: String): String? {
    val body = if (content.startsWith('\uFEFF')) content.substring(1) else content
    val cues = mutableListOf<Triple<Long, Long, String>>()
    for (raw in body.replace("\r\n", "\n").replace('\r', '\n').split('\n')) {
      val match = dialogueLine.find(raw) ?: continue
      val fields = match.groupValues[1].split(',', limit = 10)
      if (fields.size < 10) continue
      val start = parseTime(fields[1].trim()) ?: continue
      val end = parseTime(fields[2].trim()) ?: continue
      if (end <= start) continue
      val text =
        fields[9]
          .replace(overrideTags, "")
          .replace("\\N", "\n")
          .replace("\\n", "\n")
          .replace("\\h", " ")
          .trim()
      if (text.isEmpty()) continue
      cues.add(Triple(start, end, text))
    }
    if (cues.isEmpty()) return null
    val out = StringBuilder()
    cues.sortedBy { it.first }.forEachIndexed { index, cue ->
      out.append(index + 1).append('\n')
      out.append(formatTime(cue.first)).append(" --> ").append(formatTime(cue.second)).append('\n')
      out.append(cue.third).append("\n\n")
    }
    return out.toString()
  }

  /** Writes a converted copy into [cacheRoot] and returns it, or null when not convertible. */
  fun convertToCache(file: File, cacheRoot: File): File? =
    runCatching {
        if (!file.isFile || file.length() > 8L * 1024 * 1024) return null
        val srt = convert(file.readText()) ?: return null
        val dir = File(cacheRoot, "ass_sidecar_srt")
        dir.mkdirs()
        val out = File(dir, file.nameWithoutExtension + ".srt")
        out.writeText(srt)
        out
      }
      .getOrNull()

  private fun parseTime(value: String): Long? {
    val match = assTime.find(value) ?: return null
    val h = match.groupValues[1].toLongOrNull() ?: return null
    val m = match.groupValues[2].toLongOrNull() ?: return null
    val s = match.groupValues[3].toLongOrNull() ?: return null
    val ms = match.groupValues[4].padEnd(3, '0').take(3).toLongOrNull() ?: return null
    return ((h * 60 + m) * 60 + s) * 1000 + ms
  }

  private fun formatTime(millis: Long): String {
    val h = millis / 3_600_000
    val m = (millis % 3_600_000) / 60_000
    val s = (millis % 60_000) / 1000
    val ms = millis % 1000
    return String.format(Locale.US, "%02d:%02d:%02d,%03d", h, m, s, ms)
  }
}
