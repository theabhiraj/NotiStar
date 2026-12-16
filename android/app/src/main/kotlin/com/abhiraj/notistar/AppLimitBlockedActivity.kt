package com.abhiraj.notistar

import android.app.Activity
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowInsetsController
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher

class AppLimitBlockedActivity : Activity() {

    private var blockedPackage: String = ""
    private var backCallback: OnBackInvokedCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        renderFromIntent(intent)
        registerPredictiveBackHandler()
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        if (intent != null) {
            setIntent(intent)
            renderFromIntent(intent)
        }
    }

    override fun onResume() {
        super.onResume()
        isCurrentlyVisible = true
        activeBlockedPackage = blockedPackage
    }

    override fun onPause() {
        super.onPause()
        isCurrentlyVisible = false
    }

    override fun onDestroy() {
        isCurrentlyVisible = false
        if (activeBlockedPackage == blockedPackage) {
            activeBlockedPackage = null
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            backCallback?.let { cb ->
                runCatching { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(cb) }
            }
            backCallback = null
        }
        super.onDestroy()
    }

    private fun registerPredictiveBackHandler() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && backCallback == null) {
            val cb = OnBackInvokedCallback { goHome() }
            backCallback = cb
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                cb
            )
        }
    }

    private fun renderFromIntent(targetIntent: Intent) {
        val isDark = resolveIsDarkTheme()
        applySystemBars(isDark)

        val canvasBg = Color.parseColor(if (isDark) "#090D14" else "#F6F7FA")
        val cardBg = Color.parseColor(if (isDark) "#151B26" else "#FFFFFF")
        val cardBorder = Color.parseColor(if (isDark) "#222B3A" else "#E6E8F0")
        val surfaceInput = Color.parseColor(if (isDark) "#1D2535" else "#EFF1F6")
        val inkPrimary = Color.parseColor(if (isDark) "#F3F6FC" else "#111827")
        val inkSecondary = Color.parseColor(if (isDark) "#94A3B8" else "#64748B")
        val inkTertiary = Color.parseColor(if (isDark) "#64748B" else "#94A3B8")
        val redBg = Color.parseColor(if (isDark) "#291820" else "#FDECEC")
        val redBorder = Color.parseColor(if (isDark) "#66F87171" else "#F8C4C4")
        val redInk = Color.parseColor(if (isDark) "#F87171" else "#DC2626")
        val ctaColors = if (isDark) {
            intArrayOf(Color.parseColor("#2563EB"), Color.parseColor("#6366F1"))
        } else {
            intArrayOf(Color.parseColor("#3646D8"), Color.parseColor("#4F5FF0"))
        }

        blockedPackage = targetIntent.getStringExtra(NotistarAppBlockerService.EXTRA_BLOCKED_PACKAGE) ?: ""
        activeBlockedPackage = blockedPackage
        val usedMs = targetIntent.getLongExtra(NotistarAppBlockerService.EXTRA_USED_MS, 0L)
        val limitMinutes = targetIntent.getIntExtra(NotistarAppBlockerService.EXTRA_LIMIT_MINUTES, 0)
        val strictMode = if (blockedPackage.isNotEmpty()) {
            NotistarPrefs.isStrictLimitModeForPackage(this, blockedPackage)
        } else {
            NotistarPrefs.isStrictLimitMode(this)
        }

        val appName = try {
            val info = packageManager.getApplicationInfo(blockedPackage, 0)
            packageManager.getApplicationLabel(info).toString()
        } catch (_: Exception) {
            blockedPackage
        }

        val appIconDrawable = try {
            packageManager.getApplicationIcon(blockedPackage)
        } catch (_: Exception) {
            null
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(canvasBg)
            val pad = dp(24)
            setPadding(pad, pad, pad, pad)
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            background = GradientDrawable().apply {
                setColor(cardBg)
                cornerRadius = dpF(24)
                setStroke(dp(1), cardBorder)
            }
            if (!isDark) {
                elevation = dpF(10)
            }
            val p = dp(24)
            setPadding(p, dp(28), p, p)
        }

        if (appIconDrawable != null) {
            val iconHolder = LinearLayout(this).apply {
                gravity = Gravity.CENTER
                background = GradientDrawable().apply {
                    setColor(surfaceInput)
                    cornerRadius = dpF(18)
                    setStroke(dp(1), cardBorder)
                }
                val ip = dp(10)
                setPadding(ip, ip, ip, ip)
            }
            val iconView = ImageView(this).apply {
                setImageDrawable(appIconDrawable)
            }
            iconHolder.addView(iconView, LinearLayout.LayoutParams(dp(48), dp(48)))
            card.addView(iconHolder, LinearLayout.LayoutParams(dp(68), dp(68)))
        }

        val badge = TextView(this).apply {
            text = "DAILY LIMIT REACHED"
            setTextColor(redInk)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTypeface(null, Typeface.BOLD)
            letterSpacing = 0.08f
            background = GradientDrawable().apply {
                setColor(redBg)
                cornerRadius = dpF(999)
                setStroke(dp(1), redBorder)
            }
            setPadding(dp(12), dp(5), dp(12), dp(5))
        }
        val badgeLp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(16)
        }
        card.addView(badge, badgeLp)

        val title = TextView(this).apply {
            text = "$appName is paused"
            setTextColor(inkPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 21f)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(0, dp(12), 0, 0)
        }
        card.addView(title)

        val usedMin = (usedMs / 60_000L).toInt().coerceAtLeast(limitMinutes)
        val overMin = (usedMin - limitMinutes).coerceAtLeast(0)
        val summaryCard = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(surfaceInput)
                cornerRadius = dpF(16)
                setStroke(dp(1), cardBorder)
            }
            setPadding(dp(14), dp(12), dp(14), dp(12))
        }
        val summaryText = TextView(this).apply {
            text = if (overMin > 0) {
                "Used ${usedMin}m of ${limitMinutes}m daily budget (+${overMin}m over)"
            } else {
                "Used ${usedMin}m of your ${limitMinutes}m daily budget today"
            }
            setTextColor(inkSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
        }
        summaryCard.addView(summaryText)

        val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progress = 100
            progressTintList = ColorStateList.valueOf(redInk)
            progressBackgroundTintList = ColorStateList.valueOf(cardBorder)
        }
        val barLp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(6)
        ).apply {
            topMargin = dp(10)
        }
        summaryCard.addView(bar, barLp)

        val summaryLp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(14)
            bottomMargin = dp(20)
        }
        card.addView(summaryCard, summaryLp)

        val primaryGradient = GradientDrawable(
            GradientDrawable.Orientation.LEFT_RIGHT,
            ctaColors
        ).apply {
            cornerRadius = dpF(999)
        }
        val closeBtn = Button(this).apply {
            text = "Back to Home"
            isAllCaps = false
            stateListAnimator = null
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(null, Typeface.BOLD)
            background = RippleDrawable(
                ColorStateList.valueOf(Color.parseColor("#33FFFFFF")),
                primaryGradient,
                null
            )
            setOnClickListener { goHome() }
        }
        card.addView(
            closeBtn,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(48))
        )

        if (!strictMode && blockedPackage.isNotEmpty()) {
            val secondaryBg = GradientDrawable().apply {
                setColor(surfaceInput)
                cornerRadius = dpF(999)
                setStroke(dp(1), cardBorder)
            }
            val snoozeBtn = Button(this).apply {
                text = "Allow 5 more minutes"
                isAllCaps = false
                stateListAnimator = null
                setTextColor(inkPrimary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                setTypeface(null, Typeface.BOLD)
                background = RippleDrawable(
                    ColorStateList.valueOf(Color.parseColor(if (isDark) "#22FFFFFF" else "#140F172A")),
                    secondaryBg,
                    null
                )
                setOnClickListener {
                    NotistarPrefs.setAppTempSnoozeUntil(
                        this@AppLimitBlockedActivity,
                        blockedPackage,
                        System.currentTimeMillis() + 5L * 60_000L
                    )
                    finishAndRemoveTask()
                }
            }
            val lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(46)).apply {
                topMargin = dp(10)
            }
            card.addView(snoozeBtn, lp)
        } else {
            val lockNote = TextView(this).apply {
                text = "Strict Lock is enabled for today."
                setTextColor(inkSecondary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                gravity = Gravity.CENTER
                setPadding(0, dp(14), 0, 0)
                visibility = View.VISIBLE
            }
            card.addView(lockNote)
        }

        val guardFooter = TextView(this).apply {
            text = "NotiStar App Guard • 100% offline"
            setTextColor(inkTertiary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            gravity = Gravity.CENTER
            setPadding(0, dp(18), 0, 0)
        }

        root.addView(
            card,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        )
        root.addView(guardFooter)
        setContentView(root)
    }

    private fun resolveIsDarkTheme(): Boolean {
        return when (NotistarPrefs.getThemeMode(this)) {
            "dark" -> true
            "light" -> false
            else -> (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES
        }
    }

    private fun applySystemBars(isDark: Boolean) {
        val barColor = Color.parseColor(if (isDark) "#090D14" else "#F6F7FA")
        window.setBackgroundDrawable(ColorDrawable(barColor))
        if (Build.VERSION.SDK_INT < 35) {
            @Suppress("DEPRECATION")
            window.statusBarColor = barColor
            @Suppress("DEPRECATION")
            window.navigationBarColor = barColor
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.setSystemBarsAppearance(
                if (isDark) 0 else (WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS),
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            @Suppress("DEPRECATION")
            var flags = window.decorView.systemUiVisibility
            @Suppress("DEPRECATION")
            flags = if (isDark) {
                flags and View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
            } else {
                flags or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            }
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = flags
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        goHome()
    }

    private fun goHome() {
        val homeIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
        }
        startActivity(homeIntent)
        finishAndRemoveTask()
    }

    companion object {
        @Volatile
        var isCurrentlyVisible: Boolean = false

        @Volatile
        var activeBlockedPackage: String? = null
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        ).toInt()

    private fun dpF(value: Int): Float =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        )
}
