package com.lancloud.lancloud.mcp

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import java.lang.ref.WeakReference

/**
 * MCP 本机监听器的同进程前台服务。
 *
 * 这里不创建第二个 Flutter 引擎：真正的 Streamable HTTP 监听器仍由主 Dart
 * isolate 持有。服务只负责常驻通知和进程优先级，并监听主引擎销毁/热重启；
 * 引擎消失时立即停止服务和通知，避免留下无人关闭的幽灵通知。
 *
 * 服务固定返回 START_NOT_STICKY，且清单声明 stopWithTask=true。系统杀进程时
 * 监听器与通知一起消失；用户划掉任务时服务随之停止；下次由用户启动应用时，
 * Dart 控制器再根据持久化的启用偏好决定是否恢复。
 */
class McpForegroundService : Service() {
    companion object {
        const val CHANNEL_ID = "mcp_server"
        private const val NOTIFICATION_ID = 1170000010
        private const val ACTION_START =
            "com.lancloud.lancloud.mcp.action.START"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_BODY = "body"
        private const val EXTRA_CHANNEL_NAME = "channelName"
        private const val EXTRA_CHANNEL_DESCRIPTION = "channelDescription"

        private var engineReference: WeakReference<FlutterEngine>? = null
        private var pendingStartCallback: ((Boolean, String?) -> Unit)? = null

        @Volatile
        var isRunning: Boolean = false
            private set

        /** 由主引擎所在 Activity 调用；结果在服务完成 startForeground 后回调。 */
        fun start(
            context: Context,
            engine: FlutterEngine,
            title: String,
            body: String,
            channelName: String,
            channelDescription: String,
            onResult: (Boolean, String?) -> Unit,
        ) {
            pendingStartCallback?.invoke(false, "superseded")
            pendingStartCallback = onResult
            engineReference = WeakReference(engine)
            val appContext = context.applicationContext
            val intent = Intent(appContext, McpForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_BODY, body)
                putExtra(EXTRA_CHANNEL_NAME, channelName)
                putExtra(EXTRA_CHANNEL_DESCRIPTION, channelDescription)
            }
            try {
                ContextCompat.startForegroundService(appContext, intent)
            } catch (error: Exception) {
                isRunning = false
                finishPending(false, error.message ?: error.javaClass.simpleName)
            }
        }

        /** 显式关闭：同时撤销通知，不等待 Dart 侧再次调用。 */
        fun stop(context: Context) {
            val appContext = context.applicationContext
            appContext.stopService(Intent(appContext, McpForegroundService::class.java))
            isRunning = false
            val manager =
                appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            manager?.cancel(NOTIFICATION_ID)
            finishPending(false, "stopped")
        }

        private fun finishPending(success: Boolean, message: String?) {
            val callback = pendingStartCallback
            pendingStartCallback = null
            callback?.invoke(success, message)
        }
    }

    private var observedEngine: FlutterEngine? = null

    private val engineLifecycleListener =
        object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() {
                stopForEngineLoss()
            }

            override fun onEngineWillDestroy() {
                stopForEngineLoss()
            }
        }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val engine = engineReference?.get()
        if (intent?.action != ACTION_START || engine == null) {
            // START_NOT_STICKY 正常不会收到系统空 Intent 重启；即使厂商 ROM
            // 强行拉起，没有主引擎就不显示“运行中”通知。
            finishPending(false, "engine_unavailable")
            removeForegroundAndStop()
            return START_NOT_STICKY
        }
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty()
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()
        val channelName = intent.getStringExtra(EXTRA_CHANNEL_NAME).orEmpty()
        val channelDescription =
            intent.getStringExtra(EXTRA_CHANNEL_DESCRIPTION).orEmpty()
        if (title.isBlank() || body.isBlank()) {
            finishPending(false, "notification_text_missing")
            removeForegroundAndStop()
            return START_NOT_STICKY
        }
        try {
            ensureChannel(
                name = channelName.ifBlank { title },
                description = channelDescription,
            )
            val notification = buildNotification(title = title, body = body)
            startAsForeground(notification)
            attachEngine(engine)
            isRunning = true
            finishPending(true, null)
        } catch (error: Exception) {
            isRunning = false
            finishPending(false, error.message ?: error.javaClass.simpleName)
            removeForegroundAndStop()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        finishPending(false, "task_removed")
        stopForEngineLoss()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        detachEngine()
        if (isRunning) finishPending(false, "service_destroyed")
        isRunning = false
        removeForeground()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.cancel(NOTIFICATION_ID)
        super.onDestroy()
    }

    private fun attachEngine(engine: FlutterEngine) {
        if (observedEngine === engine) return
        detachEngine()
        observedEngine = engine
        engine.addEngineLifecycleListener(engineLifecycleListener)
    }

    private fun detachEngine() {
        val engine = observedEngine ?: return
        observedEngine = null
        engine.removeEngineLifecycleListener(engineLifecycleListener)
    }

    private fun stopForEngineLoss() {
        isRunning = false
        finishPending(false, "engine_unavailable")
        removeForegroundAndStop()
    }

    private fun removeForegroundAndStop() {
        removeForeground()
        stopSelf()
    }

    private fun removeForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun startAsForeground(notification: android.app.Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun ensureChannel(name: String, description: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            name,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            this.description = description
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(title: String, body: String): android.app.Notification {
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        if (launchIntent != null) {
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            builder.setContentIntent(
                PendingIntent.getActivity(this, 0, launchIntent, flags),
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(
                NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE,
            )
        }
        return builder.build()
    }
}
