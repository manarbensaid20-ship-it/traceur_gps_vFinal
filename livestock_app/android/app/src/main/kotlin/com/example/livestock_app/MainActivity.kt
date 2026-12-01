package com.example.livestock_app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit
import com.example.livestock_app.workers.AnimalSyncWorker

class MainActivity : FlutterActivity() {
    private val channelName = "livestock/native"
    private val workName = "livestock_periodic_alert_sync"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedulePeriodicSync" -> {
                        val baseUrl = call.argument<String>("baseUrl")?.trim()
                        if (baseUrl.isNullOrEmpty()) {
                            result.error("INVALID_ARGUMENT", "baseUrl is required", null)
                            return@setMethodCallHandler
                        }
                        getSharedPreferences("livestock_native", Context.MODE_PRIVATE)
                            .edit().putString("base_url", baseUrl).apply()
                        val request = PeriodicWorkRequestBuilder<AnimalSyncWorker>(
                            15, TimeUnit.MINUTES
                        ).build()
                        WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                            workName,
                            ExistingPeriodicWorkPolicy.UPDATE,
                            request
                        )
                        result.success(true)
                    }
                    "cancelPeriodicSync" -> {
                        WorkManager.getInstance(applicationContext)
                            .cancelUniqueWork(workName)
                        result.success(true)
                    }
                    "showTestNotification" -> {
                        showNotification(
                            "Traceur GPS",
                            "Les notifications natives sont activées."
                        )
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun showNotification(title: String, message: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "livestock_native_alerts"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId,
                    "Alertes du bétail",
                    NotificationManager.IMPORTANCE_HIGH
                )
            )
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) return

        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(message)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build()
        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
