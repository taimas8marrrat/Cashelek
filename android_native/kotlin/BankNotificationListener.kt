package kz.cashelek.cashelek

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Android hands over every notification of the phone. Everything except
 * payments of the banks chosen by the user is ignored here and not stored.
 */
class BankNotificationListener : NotificationListenerService() {

    override fun onListenerConnected() {
        // Those that came while the phone was restarting.
        try {
            activeNotifications?.forEach(::handle)
        } catch (_: SecurityException) {
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn?.let(::handle)
    }

    private fun handle(sbn: StatusBarNotification) {
        val store = CaptureStore(this)
        val bank = store.bank(sbn.packageName) ?: return
        if (sbn.postTime < bank.getLong("since")) return
        if (sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return

        val extras = sbn.notification.extras
        fun field(key: String) = extras.getCharSequence(key)?.toString()?.trim().orEmpty()
        val title = field(Notification.EXTRA_TITLE)
        val text = field(Notification.EXTRA_BIG_TEXT).ifEmpty { field(Notification.EXTRA_TEXT) }
        val whole = "$title $text"
        if (!money.containsMatchIn(whole) || secret.containsMatchIn(whole)) return

        val markers = bank.getJSONArray("markers")
        val payment = (0 until markers.length()).any { markers.getString(it) in whole }
        store.add(sbn.packageName, title, text, sbn.postTime, payment)
    }

    private companion object {
        val money = Regex("""\d\s*(₸|KZT|тг|тенге|теңге)""", RegexOption.IGNORE_CASE)

        /** Messages with one-time codes are never stored. */
        val secret = Regex(
            """(?<!\p{L})(код|кода|коды|кодом|пароль|пароля|code|password|otp|pin|пин|құпия\p{L}*|құпиясөз)(?!\p{L})""",
            RegexOption.IGNORE_CASE,
        )
    }
}
