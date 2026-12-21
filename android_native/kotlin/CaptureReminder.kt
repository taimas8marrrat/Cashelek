package kz.cashelek.cashelek

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import java.util.Calendar

/**
 * One notification a day at the chosen time, and only when there is something
 * to look at. It names no sums: the lock screen may be seen by others.
 */
class CaptureReminder : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        // Alarms are lost on restart, update and clock changes; the other
        // actions in the manifest only bring here to set the alarm again.
        if (intent.action == ACTION_REMIND) {
            val store = CaptureStore(context)
            if (store.toReview > 0 || store.hasPayments()) show(context, store)
        }
        schedule(context)
    }

    private fun show(context: Context, store: CaptureStore) {
        val reminder = store.config.optJSONObject("reminder") ?: return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    reminder.getString("channel"),
                    NotificationManager.IMPORTANCE_DEFAULT,
                )
            )
        }
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        manager.notify(
            NOTIFICATION_ID,
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle(reminder.getString("title"))
                .setContentText(reminder.getString("text"))
                .setContentIntent(open)
                .setAutoCancel(true)
                .build(),
        )
    }

    companion object {
        private const val ACTION_REMIND = "kz.cashelek.cashelek.REMIND"
        private const val CHANNEL = "review"
        private const val NOTIFICATION_ID = 1

        /** Sets the next alarm, or removes it when the reminder is off. */
        fun schedule(context: Context) {
            val alarms = context.getSystemService(AlarmManager::class.java)
            val intent = PendingIntent.getBroadcast(
                context,
                0,
                Intent(context, CaptureReminder::class.java).setAction(ACTION_REMIND),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val reminder = CaptureStore(context).config.optJSONObject("reminder")
            if (reminder == null) {
                alarms.cancel(intent)
                return
            }
            val minutes = reminder.getInt("minutes")
            val next = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, minutes / 60)
                set(Calendar.MINUTE, minutes % 60)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_MONTH, 1)
            }
            // Not exact on purpose: exact alarms need one more permission.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.timeInMillis, intent)
        }
    }
}
