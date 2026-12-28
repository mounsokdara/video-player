package com.mounsokdara.video_player.accessibility.livecaption.aimodeltranscribe

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

abstract class ClassicActivity : Activity() {
    protected lateinit var list: LinearLayout
    private lateinit var host: FrameLayout
    private var snackView: TextView? = null
    protected val dp: Float get() = resources.displayMetrics.density

    protected class Row(val root: LinearLayout, val title: TextView, val sub: TextView, val extra: LinearLayout)

    abstract val screenTitle: String
    abstract fun build()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = screenTitle
        list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        host = FrameLayout(this)
        host.addView(
            ScrollView(this).apply {
                setBackgroundColor(Color.BLACK)
                isFillViewport = true
                addView(list, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            },
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        )
        setContentView(host)
        build()
    }

    protected fun snack(message: String) {
        snackView?.let { host.removeView(it) }
        val bar = TextView(this).apply {
            text = message
            textSize = 14f
            setTextColor(Color.WHITE)
            setPadding((16 * dp).toInt(), (12 * dp).toInt(), (16 * dp).toInt(), (12 * dp).toInt())
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#323232"))
                cornerRadius = 8 * dp
            }
            alpha = 0f
        }
        snackView = bar
        val margin = (16 * dp).toInt()
        host.addView(
            bar,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM).apply {
                setMargins(margin, margin, margin, margin * 2)
            }
        )
        bar.animate().alpha(1f).setDuration(150).start()
        bar.postDelayed({
            bar.animate().alpha(0f).setDuration(200).withEndAction {
                host.removeView(bar)
                if (snackView === bar) snackView = null
            }.start()
        }, 2500)
    }

    protected fun addRow(titleText: String, subtitle: String?, trailing: View?, onClick: () -> Unit): Row {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = (64 * dp).toInt()
            setPadding((14 * dp).toInt(), (10 * dp).toInt(), (10 * dp).toInt(), (10 * dp).toInt())
            setBackgroundResource(android.R.drawable.list_selector_background)
            isClickable = true
            isFocusable = true
            setOnClickListener { onClick() }
        }
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(this).apply {
            text = titleText
            textSize = 21f
            setTextColor(Color.WHITE)
        }
        val s = TextView(this).apply {
            text = subtitle ?: ""
            textSize = 15f
            setTextColor(Color.parseColor("#B0B0B0"))
            visibility = if (subtitle.isNullOrEmpty()) View.GONE else View.VISIBLE
        }
        val extra = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        col.addView(t)
        col.addView(s)
        col.addView(extra)
        root.addView(col, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (trailing != null) {
            root.addView(
                trailing,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { leftMargin = (8 * dp).toInt() }
            )
        }
        list.addView(root, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        list.addView(
            View(this).apply { setBackgroundColor(Color.parseColor("#2E2E2E")) },
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1)
        )
        return Row(root, t, s, extra)
    }

    protected fun addHeader(text: String) {
        list.addView(TextView(this).apply {
            this.text = text
            textSize = 15f
            setTextColor(Color.parseColor("#90CAF9"))
            setPadding((14 * dp).toInt(), (18 * dp).toInt(), (14 * dp).toInt(), (6 * dp).toInt())
        })
    }

    protected fun rebuild() {
        list.removeAllViews()
        build()
    }

    protected fun chevron(): TextView = TextView(this).apply {
        text = "\u203A"
        textSize = 32f
        setTextColor(Color.parseColor("#888888"))
    }
}
