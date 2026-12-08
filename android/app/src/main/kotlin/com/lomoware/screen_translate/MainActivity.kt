package com.lomoware.screen_translate

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.BinaryMessenger
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.lomoware.screen_translate/screen_capture"
    private val PERMISSION_CODE = 1000
    private var screenCaptureService: ScreenCaptureService? = null
    private var pendingResult: MethodChannel.Result? = null
    private val TAG = "MainActivity"
    private var permissionData: Intent? = null
    private val OVERLAY_CHANNEL = "com.lomoware.screen_translate/overlay"
    private val MODEL_DOWNLOAD_CHANNEL = "com.lomoware.screen_translate/model_download"
    private val FEEDBACK_CHANNEL = "com.lomoware.screen_translate/feedback"
    private val ACCESSIBILITY_CHANNEL = "com.lomoware.screen_translate/accessibility"

    companion object {
        // Null until the Flutter engine is attached. Services can be started
        // by the system without this Activity ever being created (e.g. a
        // pending start intent re-delivered after the process was killed in
        // the background), so callers must handle null instead of crashing.
        @Volatile
        var binaryMessenger: BinaryMessenger? = null

        // Shared by every MainActivity instance, so recreating the Activity
        // (e.g. on rotation) doesn't leak a thread each time.
        private val modelDownloadExecutor = Executors.newSingleThreadExecutor()
        private val mainHandler = Handler(Looper.getMainLooper())
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val binaryMessenger = flutterEngine.dartExecutor.binaryMessenger
        Companion.binaryMessenger = binaryMessenger
        screenCaptureService = ScreenCaptureService(context, this)

        MethodChannel(binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestScreenCapture" -> {
                    Log.d(TAG, "Requesting screen capture permission")
                    pendingResult = result
                    startScreenCapture()
                }
                "startScreenCapture" -> {
                    try {
                        val resultCode = call.argument<Int>("resultCode") ?: Activity.RESULT_CANCELED
                        Log.d(TAG, "Starting screen capture with result code: $resultCode")
                        Log.d(TAG, "Permission data available: ${permissionData != null}")
                        
                        if (resultCode != Activity.RESULT_OK) {
                            result.error("PERMISSION_DENIED", "Screen capture permission denied", null)
                            return@setMethodCallHandler
                        }

                        if (permissionData == null) {
                            result.error("NO_PERMISSION_DATA", "No screen capture permission data available", null)
                            return@setMethodCallHandler
                        }
                        
                        // Log the permission data before starting projection
                        Log.d(TAG, "Permission Intent: $permissionData")
                        Log.d(TAG, "Permission Intent extras: ${permissionData?.extras}")
                        Log.d(TAG, "Permission Intent flags: ${permissionData?.flags}")
                        
                        // Create a fresh copy of the permission data
                        val permissionIntent = Intent(permissionData).apply {
                            flags = permissionData!!.flags
                            action = permissionData!!.action
                            data = permissionData!!.data
                            permissionData!!.extras?.let { putExtras(it) }
                        }
                        
                        Log.d(TAG, "Copied Permission Intent: $permissionIntent")
                        Log.d(TAG, "Copied Permission Intent extras: ${permissionIntent.extras}")
                        Log.d(TAG, "Copied Permission Intent flags: ${permissionIntent.flags}")
                        
                        screenCaptureService?.startProjection(resultCode, permissionIntent, result)
                    } catch (e: Exception) {
                        Log.e(TAG, "Error starting screen capture", e)
                        result.error("START_ERROR", "Failed to start screen capture: ${e.message}", null)
                    }
                }
                "stopScreenCapture" -> {
                    screenCaptureService?.stopProjection()
                    result.success(null)
                }
                "captureScreen" -> {
                    screenCaptureService?.captureScreen(result)
                }
                "requestFreshFrame" -> {
                    screenCaptureService?.requestFreshFrame()
                    result.success(null)
                }
                "dropPendingFrame" -> {
                    screenCaptureService?.dropPendingFrame()
                    result.success(null)
                }
                "getTranslationMode" -> {
                    val translationMode = OverlayService.getInstance()?.getCurrentTranslationMode() ?: "auto"
                    result.success(translationMode)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(binaryMessenger, MODEL_DOWNLOAD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMlKitDownloadProgress" -> {
                    val lang = call.argument<String>("lang")
                    // Polled every 400 ms during a download; the query is an
                    // IPC to the downloads provider, so keep it off the main
                    // thread (which also drives live capture and overlays).
                    modelDownloadExecutor.execute {
                        val progress = try {
                            lang?.let { MlKitDownloadProgress.query(applicationContext, it) }
                        } catch (e: Exception) {
                            Log.w(TAG, "getMlKitDownloadProgress failed", e)
                            null
                        }
                        val reply = progress?.let {
                            mapOf("downloaded" to it.downloaded, "total" to it.total, "waiting" to it.waiting)
                        }
                        mainHandler.post { result.success(reply) }
                    }
                }
                else -> result.notImplemented()
            }
        }

        // "Send feedback by email" (Settings and the download error dialog).
        // Which product flavor this APK is (paid / lite); lib/app_flavor.dart.
        MethodChannel(binaryMessenger, "com.lomoware.screen_translate/flavor").setMethodCallHandler { call, result ->
            if (call.method == "getFlavor") result.success(BuildConfig.FLAVOR) else result.notImplemented()
        }

        MethodChannel(binaryMessenger, FEEDBACK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // Installed versionName+versionCode, so the email always
                // matches what Play shipped.
                "getAppVersion" -> {
                    try {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        @Suppress("DEPRECATION")
                        val code = if (android.os.Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                        result.success("${info.versionName}+$code")
                    } catch (e: Exception) {
                        result.success(null)
                    }
                }
                // ACTION_SENDTO with a mailto: URI only matches email apps.
                // Subject/body ride both in the URI and as extras, since some
                // mail apps read only one of the two.
                "sendEmail" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) {
                        result.success(false)
                    } else {
                        val intent = Intent(Intent.ACTION_SENDTO, android.net.Uri.parse(uri)).apply {
                            call.argument<String>("subject")?.let { putExtra(Intent.EXTRA_SUBJECT, it) }
                            call.argument<String>("body")?.let { putExtra(Intent.EXTRA_TEXT, it) }
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (e: android.content.ActivityNotFoundException) {
                            Log.w(TAG, "No email app for feedback", e)
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Accessibility explainer outcome, picked up by Dart for analytics.
        MethodChannel(binaryMessenger, ACCESSIBILITY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // Dart decides when to explain the accessibility service:
                // after a first translation has been shown, not at startup.
                // Still a one-time prompt, and still shown before the user
                // can enable the service, so the disclosure stays where the
                // Play policy needs it.
                "showAccessibilityExplainer" -> {
                    try {
                        // `this`, not applicationContext: Dart calls this while
                        // MainActivity is resumed, and starting the explainer
                        // from the visible activity is what keeps the launch
                        // clear of the background-activity-launch restrictions.
                        result.success(AccessibilityPermissionDialog(this@MainActivity).show())
                    } catch (e: Exception) {
                        Log.e(TAG, "Error showing accessibility explainer", e)
                        result.success(false)
                    }
                }
                "takeAccessibilityFunnel" -> {
                    try {
                        val store = AccessibilityFunnelStore.forContext(this)
                        result.success(store.take {
                            AccessibilityPermissionDialog.isServiceEnabled(applicationContext)
                        })
                    } catch (e: Exception) {
                        Log.e(TAG, "Error reading accessibility funnel", e)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Set up overlay channel
        MethodChannel(binaryMessenger, OVERLAY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "checkOverlayPermission" -> {
                    result.success(OverlayService.hasOverlayPermission(this))
                }
                "requestOverlayPermission" -> {
                    OverlayService.requestOverlayPermission(this)
                    result.success(true)
                }
                "showToast" -> {
                    val text = call.argument<String>("text")
                    if (text != null) {
                        android.widget.Toast.makeText(this@MainActivity, text, android.widget.Toast.LENGTH_LONG).show()
                    }
                    result.success(true)
                }
                "showTranslationOverlay" -> {
                    val text = call.argument<String>("text")
                    val x = call.argument<Number>("x")?.toFloat()
                    val y = call.argument<Number>("y")?.toFloat()
                    val width = call.argument<Number>("width")?.toFloat()
                    val height = call.argument<Number>("height")?.toFloat()
                    val id = call.argument<Number>("id")?.toInt()
                    val overlayColor = call.argument<Number>("overlayColor")?.toInt()
                    val backgroundColor = call.argument<Number>("backgroundColor")?.toInt()
                    val isLight = call.argument<Boolean>("isLight")
                    val imgWidth = call.argument<Number>("imgWidth")?.toFloat()
                    val imgHeight = call.argument<Number>("imgHeight")?.toFloat()
                    
                    // Debug logging for colors and all params
                    Log.d(TAG, "showTranslationOverlay: text='${text?.take(30)}', id=$id, x=$x, y=$y, w=$width, h=$height")
                    Log.d(TAG, "showTranslationOverlay: overlayColor=${overlayColor?.let { String.format("#%08X", it) }}, bgColor=${backgroundColor?.let { String.format("#%08X", it) }}, isLight=$isLight")
                    Log.d(TAG, "showTranslationOverlay: imgW=$imgWidth, imgH=$imgHeight")
                    
                    if (text != null && id != null) {
                        val intent = Intent(this, OverlayService::class.java)
                        intent.action = "show"
                        intent.putExtra("text", text)
                        intent.putExtra("id", id)
                        if (x != null && y != null) {
                            intent.putExtra("x", x)
                            intent.putExtra("y", y)
                        }
                        if (width != null) {
                            intent.putExtra("width", width)
                        }
                        if (height != null) {
                            intent.putExtra("height", height)
                        }
                        if (overlayColor != null) {
                            intent.putExtra("overlayColor", overlayColor)
                        }
                        if (backgroundColor != null) {
                            intent.putExtra("backgroundColor", backgroundColor)
                        }
                        if (isLight != null) {
                            intent.putExtra("isLight", isLight)
                        }
                        if (imgWidth != null) {
                            intent.putExtra("imgWidth", imgWidth)
                        }
                        if (imgHeight != null) {
                            intent.putExtra("imgHeight", imgHeight)
                        }
                        call.argument<Number>("reportShownForSession")?.let {
                            intent.putExtra("reportShownForSession", it.toLong())
                        }
                        startService(intent)
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGUMENT", "Text and id arguments are required", null)
                    }
                }
                "hideTranslationOverlay" -> {
                    val intent = Intent(this, OverlayService::class.java)
                    intent.action = "hideAll"
                    startService(intent)
                    result.success(true)
                }
                "hideTranslationOverlayById" -> {
                    val id = call.argument<Number>("id")?.toInt()
                    if (id != null) {
                        val intent = Intent(this, OverlayService::class.java)
                        intent.action = "hideOne"
                        intent.putExtra("id", id)
                        startService(intent)
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGUMENT", "id argument is required", null)
                    }
                }
                "stopTranslationOverlay" -> {
                    val intent = Intent(this, OverlayService::class.java)
                    intent.action = "stop"
                    startService(intent)
                    result.success(true)
                }
                "startTranslationOverlay" -> {
                    val intent = Intent(this, OverlayService::class.java)
                    intent.action = "start"
                    startService(intent)
                    result.success(true)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    private fun startScreenCapture() {
        try {
            val mpManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            startActivityForResult(mpManager.createScreenCaptureIntent(), PERMISSION_CODE)
        } catch (e: Exception) {
            Log.e(TAG, "Error requesting screen capture", e)
            pendingResult?.error("REQUEST_ERROR", "Failed to request screen capture: ${e.message}", null)
            pendingResult = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        
        if (requestCode == PERMISSION_CODE) {
            Log.d(TAG, "Received activity result: code=$resultCode")
            Log.d(TAG, "Received Intent data: $data")
            Log.d(TAG, "Received Intent extras: ${data?.extras}")
            
            if (resultCode == Activity.RESULT_OK && data != null) {
                // Store a copy of the permission data
                permissionData = Intent(data).apply {
                    flags = data.flags
                    action = data.action
                    this.data = data.data
                    data.extras?.let { putExtras(it) }
                }
                
                Log.d(TAG, "Stored permission Intent: $permissionData")
                Log.d(TAG, "Stored permission Intent extras: ${permissionData?.extras}")
                
                val intentData = mapOf(
                    "resultCode" to resultCode,
                    "intentAction" to (data.action ?: ""),
                    "intentFlags" to data.flags,
                    "intentDataString" to (data.dataString ?: "")
                )
                Log.d(TAG, "Screen capture permission granted, sending result")
                pendingResult?.success(intentData)
            } else {
                Log.e(TAG, "Screen capture permission denied")
                pendingResult?.error("PERMISSION_DENIED", "Screen capture permission denied", null)
            }
            pendingResult = null
        }
    }
}
