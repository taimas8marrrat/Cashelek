"""Puts the app's own Android code into the generated android/ folder.

Run from the repository root after `flutter create --platforms=android`.
"""
import pathlib
import re
import shutil

PERMISSIONS = """
    <uses-permission android:name="android.permission.USE_BIOMETRIC"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
"""

COMPONENTS = """
        <service
            android:name=".BankNotificationListener"
            android:exported="true"
            android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE">
            <intent-filter>
                <action android:name="android.service.notification.NotificationListenerService"/>
            </intent-filter>
        </service>
        <receiver android:name=".CaptureReminder" android:exported="false">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
                <action android:name="android.intent.action.TIME_SET"/>
                <action android:name="android.intent.action.TIMEZONE_CHANGED"/>
            </intent-filter>
        </receiver>
    """

here = pathlib.Path(__file__).parent
main = pathlib.Path("android/app/src/main")

generated = next(main.rglob("MainActivity.kt"))
for source in (here / "kotlin").glob("*.kt"):
    shutil.copy(source, generated.parent / source.name)

manifest = main / "AndroidManifest.xml"
text = manifest.read_text()
if "BankNotificationListener" not in text:
    text, opened = re.subn(r"\n\s*<application", PERMISSIONS + r"\g<0>", text, count=1)
    text, closed = re.subn(r"</application>", COMPONENTS + "</application>", text, count=1)
    if not (opened and closed):
        raise SystemExit("AndroidManifest.xml has an unexpected form")
    manifest.write_text(text)
