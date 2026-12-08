package com.abhiraj.notistar

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

class AppLimitBlockedActivity : Activity() {

    private var blockedPackage: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        blockedPackage = intent.getStringExtra(NotistarAppBlockerService.EXTRA_BLOCKED_PACKAGE) ?: ""
        val usedMs = intent.getLongExtra(NotistarAppBlockerService.EXTRA_USED_MS, 0L)
        val limitMinutes = intent.getIntExtra(NotistarAppBlockerService.EXTRA_LIMIT_MINUTES, 0)
        val strictMode = NotistarPrefs.isStrictLimitMode(this)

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
            setBackgroundColor(Color.parseColor("#0C0F16"))
            val pad = dp(28)
            setPadding(pad, pad, pad, pad)
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#151924"))
                cornerRadius = dpF(24)
                setStroke(dp(1), Color.parseColor("#232838"))
            }
            val p = dp(26)
            setPadding(p, p, p, p)
        }

        if (appIconDrawable != null) {
            val iconView = ImageView(this).apply {
                setImageDrawable(appIconDrawable)
            }
            card.addView(iconView, LinearLayout.LayoutParams(dp(64), dp(64)))
        }

        val badge = TextView(this).apply {
            text = "DAILY LIMIT REACHED"
            setTextColor(Color.parseColor("#6E7DFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            setTypeface(null, Typeface.BOLD)
            letterSpacing = 0.08f
            setPadding(0, dp(16), 0, dp(6))
        }
        card.addView(badge)

        val title = TextView(this).apply {
            text = "$appName is paused"
            setTextColor(Color.parseColor("#F1F3F9"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 21f)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        card.addView(title)

        val usedMin = (usedMs / 60_000L).toInt()
        val subtitle = TextView(this).apply {
            text = "You've spent ${usedMin}m of your ${limitMinutes}m daily budget for $appName today."
            setTextColor(Color.parseColor("#8E96B0"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(22))
        }
        card.addView(subtitle)

        val closeBtn = Button(this).apply {
            text = "Back to Home"
            isAllCaps = false
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#4858EB"))
                cornerRadius = dpF(14)
            }
            setOnClickListener { goHome() }
        }
        card.addView(
            closeBtn,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(48))
        )

        if (!strictMode && blockedPackage.isNotEmpty()) {
            val snoozeBtn = Button(this).apply {
                text = "Allow 5 more minutes"
                isAllCaps = false
                setTextColor(Color.parseColor("#F1F3F9"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                setTypeface(null, Typeface.BOLD)
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#1D2232"))
                    cornerRadius = dpF(14)
                    setStroke(dp(1), Color.parseColor("#2C334A"))
                }
                setOnClickListener {
                    NotistarPrefs.setAppTempSnoozeUntil(
                        this@AppLimitBlockedActivity,
                        blockedPackage,
                        System.currentTimeMillis() + 5L * 60_000L
                    )
                    finish()
                }
            }
            val lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(46)).apply {
                topMargin = dp(10)
            }
            card.addView(snoozeBtn, lp)
        } else {
            val lockNote = TextView(this).apply {
                text = "Strict Lock is enabled for today."
                setTextColor(Color.parseColor("#8E96B0"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                gravity = Gravity.CENTER
                setPadding(0, dp(12), 0, 0)
                visibility = View.VISIBLE
            }
            card.addView(lockNote)
        }

        root.addView(
            card,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        )
        setContentView(root)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        goHome()
    }

    private fun goHome() {
        val homeIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        startActivity(homeIntent)
        finish()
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
