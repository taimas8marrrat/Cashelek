package kz.cashelek.cashelek

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** Fingerprint and face unlock need a FragmentActivity. */
class MainActivity : FlutterFragmentActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cashelek/capture")
            .setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        val store = CaptureStore(this)
        when (call.method) {
            "status" -> result.success(
                mapOf(
                    "access" to hasAccess(),
                    "notifications" to NotificationManagerCompat.from(this).areNotificationsEnabled(),
                )
            )
            "configure" -> {
                store.config = JSONObject(call.arguments as Map<*, *>)
                CaptureReminder.schedule(this)
                if (hasAccess()) NotificationListenerService.requestRebind(listener())
                result.success(null)
            }
            "read" -> result.success(store.read())
            "remove" -> {
                store.remove((call.arguments as List<*>).map { it as Int }.toSet())
                result.success(null)
            }
            "setToReview" -> {
                store.toReview = call.arguments as Int
                result.success(null)
            }
            "askNotifications" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
                }
                result.success(null)
            }
            "openAccess" -> {
                openAccess()
                result.success(null)
            }
            "openAppInfo" -> {
                startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null),
                    )
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun listener() = ComponentName(this, BankNotificationListener::class.java)

    private fun hasAccess() =
        packageName in NotificationManagerCompat.getEnabledListenerPackages(this)

    private fun openAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivity(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                        Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                        listener().flattenToString(),
                    )
                )
                return
            } catch (_: ActivityNotFoundException) {
            }
        }
        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
    }
}
