package com.example.livestock_app.workers

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL

/** Periodically checks the authenticated Django alerts endpoint. */
class AnimalSyncWorker(
    context: Context,
    params: WorkerParameters
) : Worker(context, params) {

    override fun doWork(): Result {
        val token = applicationContext
            .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.access_token", null)
            ?: return Result.success() // No logged-in user.

        val baseUrl = applicationContext
            .getSharedPreferences("livestock_native", Context.MODE_PRIVATE)
            .getString("base_url", null)
            ?: return Result.failure()

        var connection: HttpURLConnection? = null
        return try {
            connection = (URL("${baseUrl.trimEnd('/')}/api/alerts/")
                .openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15000
                readTimeout = 15000
                setRequestProperty("Authorization", "Bearer $token")
                setRequestProperty("Accept", "application/json")
            }

            if (connection.responseCode == 401) return Result.success()
            if (connection.responseCode !in 200..299) return Result.retry()

            val body = connection.inputStream.bufferedReader().use { it.readText() }
            val alerts = JSONArray(body) // Existing Flutter screen expects a JSON list.
            val prefs = applicationContext.getSharedPreferences(
                "livestock_native", Context.MODE_PRIVATE
            )
            val newest = if (alerts.length() > 0) alerts.optJSONObject(0) else null
            if (newest != null) {
                // The app's alerts API exposes alert_type, severity, message,
                // tracker_id and ts/created_at. Use a stable fallback key if
                // the backend does not return an explicit id.
                val newestId = newest.opt("id")?.toString()
                    ?: listOf(
                        newest.optString("alert_type", "ALERT"),
                        newest.optString("tracker_id", ""),
                        newest.optString("ts", newest.optString("created_at", "")),
                        newest.optString("message", "")
                    ).joinToString("|")
                val lastId = prefs.getString("last_alert_id", null)

                // First run records the latest known alert without generating
                // a notification for an old event.
                if (lastId != null && newestId != lastId) {
                    val title = newest.optString("alert_type", "Nouvelle alerte du bétail")
                    val message = newest.optString("message", "Une nouvelle alerte est disponible.")
                    val tracker = newest.optString("tracker_id", "")
                    showAlert(title, if (tracker.isNotBlank()) "$message (Tracker: $tracker)" else message)
                }
                prefs.edit().putString("last_alert_id", newestId).apply()
            }
            Result.success()
        } catch (_: Exception) {
            Result.retry()
        } finally {
            connection?.disconnect()
        }
    }

    private fun showAlert(title: String, message: String) {
        val context = applicationContext
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(
                context, Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) return

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
        val channelId = "livestock_native_alerts"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Alertes du bétail", NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(title)
            .setContentText(message)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build()
        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
