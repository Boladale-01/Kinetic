package com.kinetic.kinetic_app

import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.*
import android.widget.Button
import android.widget.FrameLayout
import android.app.Activity
import android.os.Vibrator
import android.os.VibrationEffect
import android.os.Build
import kotlin.math.*

/**
 * VoidLockActivity — Full-screen AMOLED black overlay shown when a blocked app
 * is detected. Contains the 15-second high-friction hold mechanic with
 * KineticEnergyRing drawn on a SurfaceView.
 */
class VoidLockActivity : Activity() {

    companion object {
        @JvmStatic
        var isOverlayVisible = false
    }

    private val kHoldMs = 15_000L
    private var holdStartTime = 0L
    private var holdProgress = 0.0f
    private var isHolding = false
    private var isShattering = false

    private lateinit var ringView: KineticRingView
    private lateinit var contentView: VoidContentView
    private var lockUntilMs = 0L
    private val timerUpdateHandler = Handler(Looper.getMainLooper())
    private val timerUpdateRunnable = object : Runnable {
        override fun run() {
            val now = System.currentTimeMillis()
            val remaining = ((lockUntilMs - now) / 1000L).coerceAtLeast(0L)
            contentView.remainingSec = remaining
            if (remaining > 0) {
                timerUpdateHandler.postDelayed(this, 1000L)
            } else {
                finish()
            }
        }
    }
    private val handler = Handler(Looper.getMainLooper())
    private val tickRunnable = object : Runnable {
        override fun run() {
            if (!isHolding) return
            val elapsed = System.currentTimeMillis() - holdStartTime
            holdProgress = (elapsed.toFloat() / kHoldMs).coerceIn(0f, 1f)
            ringView.setProgress(holdProgress, isHolding, isShattering)

            triggerVibration(elapsed)

            if (holdProgress >= 1f) {
                // SUCCESS — log bypass and finish
                logBypass()
                clearVoidLock()
                finish()
                return
            }
            handler.postDelayed(this, 16L) // ~60fps
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Clear fullscreen override notification
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
        nm?.cancel(9999)

        // Full screen / over lock screen
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
            WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD or
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
            WindowManager.LayoutParams.FLAG_FULLSCREEN
        )
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        )

        val taskName = intent.getStringExtra("task_name") ?: "DEEP WORK FOCUS"
        this.lockUntilMs = intent.getLongExtra("lock_until_ms", 0L)
        val remainingSec = ((this.lockUntilMs - System.currentTimeMillis()) / 1000L).coerceAtLeast(0L)
        val lockType = intent.getStringExtra("lock_type") ?: "task"
        val lockReason = intent.getStringExtra("lock_reason") ?: "incomplete"

        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)

        // Grid background
        val gridView = GridBackgroundView(this)
        root.addView(gridView, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT
        ))

        // Content overlay
        contentView = VoidContentView(this, taskName, remainingSec, lockType, lockReason)
        root.addView(contentView, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT
        ))

        if (lockType != "task" && remainingSec > 0) {
            timerUpdateHandler.post(timerUpdateRunnable)
        }

        // Kinetic ring (touch target at bottom)
        ringView = KineticRingView(this)
        val ringSize = (resources.displayMetrics.density * 180).toInt()
        val ringParams = FrameLayout.LayoutParams(ringSize, ringSize + 80).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            bottomMargin = (resources.displayMetrics.density * 80).toInt()
        }
        root.addView(ringView, ringParams)

        if (lockType == "task") {
            ringView.visibility = View.GONE

            // Check passcode from Flutter SharedPreferences
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val passcode = prefs.getString("flutter.void_passcode", "") ?: ""
            if (passcode.isNotEmpty()) {
                val overrideBtn = Button(this).apply {
                    text = "[ EMERGENCY OVERRIDE ]"
                    setBackgroundColor(Color.TRANSPARENT)
                    setTextColor(Color.parseColor("#FFB800"))
                    textSize = 12f
                    typeface = Typeface.MONOSPACE
                    setPadding(16, 16, 16, 16)
                    setOnClickListener {
                        showPinPad(root, passcode)
                    }
                }
                val btnParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                    bottomMargin = (resources.displayMetrics.density * 60).toInt()
                }
                root.addView(overrideBtn, btnParams)
            }
        }

        setContentView(root)

        // Touch listener for the ring
        ringView.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    if (!isShattering) {
                        isHolding = true
                        holdStartTime = System.currentTimeMillis()
                        handler.post(tickRunnable)
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (isHolding && holdProgress < 1f) {
                        isHolding = false
                        isShattering = true
                        handler.removeCallbacks(tickRunnable)
                        ringView.setProgress(holdProgress, false, true)
                        // Reset after shatter animation
                        handler.postDelayed({
                            isShattering = false
                            holdProgress = 0f
                            ringView.setProgress(0f, false, false)
                        }, 700L)
                    }
                }
            }
            true
        }
    }

    private fun showPinPad(root: FrameLayout, correctPin: String) {
        val context = this
        val pinPadLayout = android.widget.LinearLayout(context).apply {
            orientation = android.widget.LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#FC000000")) // AMOLED black overlay
            setPadding(32, 32, 32, 32)
        }

        val titleView = android.widget.TextView(context).apply {
            text = "ENTER VOID PASSCODE"
            setTextColor(Color.parseColor("#FFB800"))
            textSize = 16f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 48)
        }
        pinPadLayout.addView(titleView)

        val enteredPinText = android.widget.TextView(context).apply {
            text = ""
            setTextColor(Color.WHITE)
            textSize = 24f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 48)
        }
        pinPadLayout.addView(enteredPinText)

        var enteredPin = ""

        fun updateDots() {
            enteredPinText.text = "* ".repeat(enteredPin.length)
        }

        val gridLayout = android.widget.GridLayout(context).apply {
            columnCount = 3
            rowCount = 4
            alignmentMode = android.widget.GridLayout.ALIGN_BOUNDS
        }

        val btnListener = View.OnClickListener { v ->
            val digit = (v as Button).text.toString()
            if (enteredPin.length < 4) {
                enteredPin += digit
                updateDots()
                if (enteredPin.length == 4) {
                    if (enteredPin == correctPin) {
                        // Pin correct! Display choice overlay inside the PIN pad
                        pinPadLayout.removeAllViews()
                        
                        val choiceTitle = android.widget.TextView(context).apply {
                            text = "PASSCODE VERIFIED"
                            setTextColor(Color.parseColor("#00CC44"))
                            textSize = 16f
                            typeface = Typeface.MONOSPACE
                            gravity = Gravity.CENTER
                            setPadding(0, 0, 0, 48)
                        }
                        pinPadLayout.addView(choiceTitle)

                        val bypassBtn = Button(context).apply {
                            text = "[ BYPASS FOR 5 MINUTES ]"
                            setBackgroundColor(Color.TRANSPARENT)
                            setTextColor(Color.WHITE)
                            textSize = 14f
                            typeface = Typeface.MONOSPACE
                            setPadding(16, 32, 16, 32)
                            setOnClickListener {
                                val prefs = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
                                val bypassUntil = System.currentTimeMillis() + 5 * 60 * 1000L
                                prefs.edit().putLong("bypass_until", bypassUntil).apply()
                                finish()
                            }
                        }
                        pinPadLayout.addView(bypassBtn)

                        val turnOffBtn = Button(context).apply {
                            text = "[ TURN OFF THE VOID ]"
                            setBackgroundColor(Color.TRANSPARENT)
                            setTextColor(Color.parseColor("#FF3333"))
                            textSize = 14f
                            typeface = Typeface.MONOSPACE
                            setPadding(16, 32, 16, 32)
                            setOnClickListener {
                                clearVoidLock()
                                finish()
                            }
                        }
                        pinPadLayout.addView(turnOffBtn)
                    } else {
                        // Pin incorrect! Reset
                        enteredPin = ""
                        updateDots()
                        titleView.text = "INCORRECT CODE"
                        titleView.setTextColor(Color.RED)
                        handler.postDelayed({
                            titleView.text = "ENTER VOID PASSCODE"
                            titleView.setTextColor(Color.parseColor("#FFB800"))
                        }, 1500L)
                    }
                }
            }
        }

        // Add 1-9 buttons
        for (i in 1..9) {
            val btn = Button(context).apply {
                text = i.toString()
                setBackgroundColor(Color.TRANSPARENT)
                setTextColor(Color.WHITE)
                textSize = 20f
                typeface = Typeface.MONOSPACE
                setOnClickListener(btnListener)
            }
            val params = android.widget.GridLayout.LayoutParams().apply {
                width = (resources.displayMetrics.density * 70).toInt()
                height = (resources.displayMetrics.density * 70).toInt()
            }
            gridLayout.addView(btn, params)
        }

        // Add CLEAR button
        val clearBtn = Button(context).apply {
            text = "CLR"
            setBackgroundColor(Color.TRANSPARENT)
            setTextColor(Color.WHITE)
            textSize = 14f
            typeface = Typeface.MONOSPACE
            setOnClickListener {
                enteredPin = ""
                updateDots()
            }
        }
        val clearParams = android.widget.GridLayout.LayoutParams().apply {
            width = (resources.displayMetrics.density * 70).toInt()
            height = (resources.displayMetrics.density * 70).toInt()
        }
        gridLayout.addView(clearBtn, clearParams)

        // Add 0 button
        val zeroBtn = Button(context).apply {
            text = "0"
            setBackgroundColor(Color.TRANSPARENT)
            setTextColor(Color.WHITE)
            textSize = 20f
            typeface = Typeface.MONOSPACE
            setOnClickListener(btnListener)
        }
        val zeroParams = android.widget.GridLayout.LayoutParams().apply {
            width = (resources.displayMetrics.density * 70).toInt()
            height = (resources.displayMetrics.density * 70).toInt()
        }
        gridLayout.addView(zeroBtn, zeroParams)

        // Add CANCEL button
        val cancelBtn = Button(context).apply {
            text = "ESC"
            setBackgroundColor(Color.TRANSPARENT)
            setTextColor(Color.WHITE)
            textSize = 14f
            typeface = Typeface.MONOSPACE
            setOnClickListener {
                root.removeView(pinPadLayout)
            }
        }
        val cancelParams = android.widget.GridLayout.LayoutParams().apply {
            width = (resources.displayMetrics.density * 70).toInt()
            height = (resources.displayMetrics.density * 70).toInt()
        }
        gridLayout.addView(cancelBtn, cancelParams)

        pinPadLayout.addView(gridLayout)

        root.addView(pinPadLayout, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT
        ))
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // BLOCKED — Void cannot be dismissed by back button
    }

    override fun onResume() {
        super.onResume()
        isOverlayVisible = true
    }

    override fun onPause() {
        super.onPause()
        timerUpdateHandler.removeCallbacks(timerUpdateRunnable)
        isOverlayVisible = false
    }

    override fun onDestroy() {
        handler.removeCallbacks(tickRunnable)
        timerUpdateHandler.removeCallbacks(timerUpdateRunnable)
        isOverlayVisible = false
        super.onDestroy()
    }

    private fun logBypass() {
        val prefs = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
        val existing = prefs.getString("bypass_log", "") ?: ""
        val ts = System.currentTimeMillis()
        prefs.edit().putString("bypass_log", "$existing|BYPASSED@$ts").apply()
    }

    private fun clearVoidLock() {
        val prefs = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean("void_active", false)
            .putString("blocked_packages", "")
            .apply()
        try {
            stopService(Intent(this, AlarmService::class.java))
        } catch (_: Exception) {}
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
        nm?.cancel(9999)
    }

    private fun triggerVibration(elapsedMs: Long) {
        val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        if (vibrator == null || !vibrator.hasVibrator()) return

        val progress = (elapsedMs.toFloat() / kHoldMs).coerceIn(0f, 1f)
        // Vibrate every 150ms
        if (elapsedMs % 150 < 16) {
            val amplitude = (50 + (progress * 205)).toInt().coerceIn(1, 255)
            val duration = (10 + (progress * 70)).toLong()

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = VibrationEffect.createOneShot(duration, amplitude)
                vibrator.vibrate(effect)
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(duration)
            }
        }
    }
}

// ── Grid background ─────────────────────────────────────────────────────────

class GridBackgroundView(context: Context) : View(context) {
    private val paint = Paint().apply {
        color = Color.argb(13, 255, 255, 255) // 0x0D white
        strokeWidth = 1f
    }

    override fun onDraw(canvas: Canvas) {
        val step = 20f * resources.displayMetrics.density
        var x = 0f
        while (x < width) { canvas.drawLine(x, 0f, x, height.toFloat(), paint); x += step }
        var y = 0f
        while (y < height) { canvas.drawLine(0f, y, width.toFloat(), y, paint); y += step }
    }
}

// ── Void content (task name + timer label) ───────────────────────────────────

class VoidContentView(
    context: Context,
    private val taskName: String,
    initialRemainingSec: Long,
    private val lockType: String = "task",
    private val lockReason: String = "incomplete"
) : View(context) {
    var remainingSec: Long = initialRemainingSec
        set(value) {
            field = value
            invalidate()
        }
    private val amber = Color.parseColor("#FFB800")

    private val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(100, 255, 255, 255)
        textSize = 10f * resources.displayMetrics.density
        typeface = Typeface.MONOSPACE
        textAlign = Paint.Align.CENTER
        letterSpacing = 0.15f
    }
    private val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 20f * resources.displayMetrics.density
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
    }
    private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = amber
        style = Paint.Style.FILL
    }
    private val badgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = amber
    }
    private val badgeTextPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.BLACK
        textSize = 9f * resources.displayMetrics.density
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
        letterSpacing = 0.15f
    }
    private val timerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 48f * resources.displayMetrics.density
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
        letterSpacing = 0.1f
    }
    private val holdHintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(60, 255, 255, 255)
        textSize = 8f * resources.displayMetrics.density
        typeface = Typeface.MONOSPACE
        textAlign = Paint.Align.CENTER
        letterSpacing = 0.05f
    }

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        val dp = resources.displayMetrics.density

        // Top-left status dot
        canvas.drawCircle(24 * dp, 56 * dp, 4 * dp, dotPaint)

        // "VOID LOCKOUT ACTIVATED" label
        labelPaint.color = amber
        canvas.drawText("VOID LOCKOUT ACTIVATED", cx, 60 * dp, labelPaint)

        // Intensity badge top-right
        val badge = "STANDARD"
        val badgeW = 70 * dp
        val badgeH = 18 * dp
        val badgeRight = width - 16 * dp
        val badgeRect = RectF(badgeRight - badgeW, 44 * dp, badgeRight, 44 * dp + badgeH)
        canvas.drawRoundRect(badgeRect, 2 * dp, 2 * dp, badgePaint)
        canvas.drawText(badge, badgeRight - badgeW / 2, 44 * dp + badgeH * 0.72f, badgeTextPaint)

        // "CURRENT FOCUS TARGET"
        val topArea = height * 0.2f
        labelPaint.color = Color.argb(100, 255, 255, 255)

        if (lockType == "task") {
            canvas.drawText("REQUIRED TASK TARGET", cx, topArea, labelPaint)
            canvas.drawText(
                taskName.uppercase().take(24),
                cx,
                topArea + 32 * dp,
                titlePaint
            )

            // Draw status text instead of timer
            val statusText = if (lockReason == "overdue") "TASK OVERDUE" else "TASK INCOMPLETE"
            timerPaint.textSize = 32f * dp
            canvas.drawText(statusText, cx, height * 0.52f, timerPaint)

            // Hint
            canvas.drawText(
                "COMPLETE THIS TASK IN KINETIC TO UNLOCK",
                cx,
                height - 50 * dp,
                holdHintPaint
            )
        } else {
            canvas.drawText("CURRENT FOCUS TARGET", cx, topArea, labelPaint)
            canvas.drawText(
                taskName.uppercase().take(24),
                cx,
                topArea + 32 * dp,
                titlePaint
            )

            // Timer countdown
            val m = remainingSec / 60
            val s = remainingSec % 60
            val timeStr = "%02d:%02d".format(m, s)
            canvas.drawText(timeStr, cx, height * 0.52f, timerPaint)

            // Hold hint
            canvas.drawText(
                "HOLD THE RING BELOW FOR 15 SECONDS TO EXIT",
                cx,
                height - 50 * dp,
                holdHintPaint
            )
        }
    }
}

// ── Kinetic Energy Ring ──────────────────────────────────────────────────────

class KineticRingView(context: Context) : View(context) {
    private var progress = 0f
    private var holding = false
    private var shattering = false
    private val rng = java.util.Random(42)

    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 6f * context.resources.displayMetrics.density
        color = Color.argb(40, 255, 255, 255)
    }
    private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 6f * context.resources.displayMetrics.density
        strokeCap = Paint.Cap.ROUND
    }
    private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val fragPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 4f * context.resources.displayMetrics.density
        strokeCap = Paint.Cap.ROUND
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 14f * context.resources.displayMetrics.density
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
    }
    private val iconPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
    }

    fun setProgress(p: Float, h: Boolean, s: Boolean) {
        progress = p; holding = h; shattering = s
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val dp = resources.displayMetrics.density
        val cx = width / 2f
        val ringArea = width.toFloat()
        val cy = ringArea / 2f
        val radius = ringArea / 2f - 14 * dp

        // Track
        canvas.drawCircle(cx, cy, radius, trackPaint)

        val amber = Color.parseColor("#FFB800")
        val red   = Color.parseColor("#FF3300")
        val purple = Color.parseColor("#9C27B0")

        if (shattering) {
            // Shatter fragments
            for (i in 0 until 12) {
                val angle = (i / 12f) * Math.PI.toFloat() * 2f
                val speed = (18f + rng.nextFloat() * 22f) * dp
                val dx = cos(angle) * speed * progress
                val dy = sin(angle) * speed * progress
                val opacity = ((1f - progress) * 255).toInt().coerceIn(0, 255)
                fragPaint.color = Color.argb(opacity, 255, 51, 0)
                val arcRect = RectF(
                    cx + dx - radius * 0.35f, cy + dy - radius * 0.35f,
                    cx + dx + radius * 0.35f, cy + dy + radius * 0.35f
                )
                canvas.drawArc(arcRect, Math.toDegrees(angle.toDouble()).toFloat(), 30f, false, fragPaint)
            }
            return
        }

        if (!holding && progress == 0f) {
            // Idle hint ring
            val hint = Paint(trackPaint).apply { color = Color.argb(60, 255, 255, 255) }
            canvas.drawCircle(cx, cy, radius, hint)
        } else {
            // Shake offset
            val shakeIntensity = progress * 8f * dp
            val shakeX = (rng.nextFloat() - 0.5f) * shakeIntensity
            val shakeY = (rng.nextFloat() - 0.5f) * shakeIntensity

            // Color interpolation
            val ringColor = when {
                progress < 0.6f -> interpolateColor(amber, red, progress / 0.6f)
                else -> interpolateColor(red, purple, (progress - 0.6f) / 0.4f)
            }

            // Glow
            val glowPaint = Paint(arcPaint).apply {
                color = Color.argb((60 * progress).toInt(), Color.red(ringColor), Color.green(ringColor), Color.blue(ringColor))
                strokeWidth = 18f * dp
                maskFilter = BlurMaskFilter(12f * dp * progress, BlurMaskFilter.Blur.NORMAL)
            }
            val arcRect = RectF(cx + shakeX - radius, cy + shakeY - radius, cx + shakeX + radius, cy + shakeY + radius)
            canvas.drawArc(arcRect, -90f, 360f * progress, false, glowPaint)

            // Main arc
            arcPaint.color = ringColor
            canvas.drawArc(arcRect, -90f, 360f * progress, false, arcPaint)

            // Leading dot
            val dotAngle = (-Math.PI / 2 + 2 * Math.PI * progress).toFloat()
            val dotX = cx + shakeX + cos(dotAngle) * radius
            val dotY = cy + shakeY + sin(dotAngle) * radius
            dotPaint.color = ringColor
            canvas.drawCircle(dotX, dotY, 5f * dp, dotPaint)
        }

        // Center icon / label
        val secsLeft = (15f * (1f - progress)).toInt().coerceAtLeast(0)
        textPaint.color = when {
            shattering -> Color.RED
            holding -> interpolateColor(Color.parseColor("#FFB800"), Color.RED, progress)
            else -> Color.argb(140, 255, 255, 255)
        }
        canvas.drawText(
            when {
                shattering -> "RESET"
                holding -> "${secsLeft}s"
                else -> "HOLD\nTO EXIT"
            },
            cx, cy + textPaint.textSize / 3f, textPaint
        )
    }

    private fun interpolateColor(from: Int, to: Int, ratio: Float): Int {
        val r = (Color.red(from) + (Color.red(to) - Color.red(from)) * ratio).toInt()
        val g = (Color.green(from) + (Color.green(to) - Color.green(from)) * ratio).toInt()
        val b = (Color.blue(from) + (Color.blue(to) - Color.blue(from)) * ratio).toInt()
        return Color.rgb(r, g, b)
    }
}
