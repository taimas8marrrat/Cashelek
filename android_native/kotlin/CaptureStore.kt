package kz.cashelek.cashelek

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Notifications waiting for the app to be opened, and the settings of the
 * capture. Private to the app; excluded from system backups like all its data.
 */
class CaptureStore(context: Context) {
    private val prefs =
        context.applicationContext.getSharedPreferences("capture", Context.MODE_PRIVATE)

    /** Reminder settings and banks, as sent by the Dart side. */
    var config: JSONObject
        get() = JSONObject(prefs.getString("config", null) ?: "{}")
        set(value) = prefs.edit().putString("config", value.toString()).apply()

    /** Recorded operations that still need the user, counted by the Dart side. */
    var toReview: Int
        get() = prefs.getInt("toReview", 0)
        set(value) = prefs.edit().putInt("toReview", value).apply()

    /** Settings of the bank with this package name, or null if it is off. */
    fun bank(packageName: String): JSONObject? {
        val banks = config.optJSONArray("banks") ?: return null
        for (i in 0 until banks.length()) {
            val bank = banks.getJSONObject(i)
            if (bank.getString("package") == packageName) return bank
        }
        return null
    }

    fun add(packageName: String, title: String, text: String, postedAt: Long, payment: Boolean) =
        synchronized(lock) {
            val queue = queue()
            for (i in 0 until queue.length()) {
                val q = queue.getJSONObject(i)
                if (q.getString("package") == packageName && q.getString("title") == title &&
                    q.getString("text") == text && q.getLong("postedAt") == postedAt
                ) return@synchronized
            }
            val id = prefs.getInt("lastId", 0) + 1
            queue.put(
                JSONObject()
                    .put("id", id)
                    .put("package", packageName)
                    .put("title", title)
                    .put("text", text)
                    .put("postedAt", postedAt)
                    .put("payment", payment)
            )
            while (queue.length() > MAX_QUEUE) queue.remove(0)
            // Written at once: the system may stop the process right after.
            prefs.edit().putInt("lastId", id).putString("queue", queue.toString()).commit()
        }

    fun read(): List<Map<String, Any>> = synchronized(lock) {
        val queue = queue()
        List(queue.length()) { i ->
            val q = queue.getJSONObject(i)
            mapOf(
                "id" to q.getInt("id"),
                "package" to q.getString("package"),
                "title" to q.getString("title"),
                "text" to q.getString("text"),
                "postedAt" to q.getLong("postedAt"),
            )
        }
    }

    /** Removes what the app has saved. Newer notifications stay. */
    fun remove(ids: Set<Int>) = synchronized(lock) {
        val queue = queue()
        val rest = JSONArray()
        for (i in 0 until queue.length()) {
            val q = queue.getJSONObject(i)
            if (q.getInt("id") !in ids) rest.put(q)
        }
        prefs.edit().putString("queue", rest.toString()).commit()
    }

    fun hasPayments(): Boolean = synchronized(lock) {
        val queue = queue()
        (0 until queue.length()).any { queue.getJSONObject(it).getBoolean("payment") }
    }

    private fun queue() = JSONArray(prefs.getString("queue", null) ?: "[]")

    private companion object {
        const val MAX_QUEUE = 2000
        val lock = Any()
    }
}
