package com.shortify.example

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Bundle
import android.net.Uri
import android.view.View
import android.widget.Button
import android.widget.TextView
import com.shortify.sdk.DeepLinks
import com.shortify.sdk.ShortifyConfig
import com.shortify.sdk.appAnalytics
import com.shortify.sdk.ShortifyException
import com.shortify.sdk.handleIntent
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

// The test observer belongs to the process. Rotation never creates another writer.
class SampleApplication : Application() {
    var collecting = false
    val opens by lazy {
        val id = getString(R.string.analytics_app_id)
        val key = getString(R.string.app_key)
        if (id.isBlank() || key.endsWith("_replace_me")) null else
            DeepLinks(key, ShortifyConfig(environment = "test")).appAnalytics(this, id)
    }
}

class MainActivity : Activity() {
    private val scope = MainScope()
    private var lookup: Job? = null
    private val links by lazy {
        getString(R.string.app_key).takeUnless { it.endsWith("_replace_me") }?.let { DeepLinks(it) }
    }
    private lateinit var message: TextView

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.main)
        message = findViewById(R.id.result)
        val sample = application as SampleApplication
        sample.opens?.let { analytics ->
            val allow = findViewById<Button>(R.id.allow_opens)
            val clear = findViewById<Button>(R.id.clear_opens)
            allow.visibility = View.VISIBLE
            clear.visibility = View.VISIBLE
            fun refresh() {
                allow.isEnabled = !sample.collecting
                allow.setText(if (sample.collecting) R.string.opens_enabled else R.string.allow_opens)
            }
            refresh()
            allow.setOnClickListener {
                analytics.enable() // No reliable launch history in the sample.
                sample.collecting = true
                refresh()
            }
            clear.setOnClickListener {
                sample.collecting = false
                analytics.disableAndClear().whenComplete { ok, _ ->
                    runOnUiThread {
                        refresh()
                        clear.setText(if (ok == true) R.string.clear_opens else R.string.opens_failed)
                    }
                }
            }
        }
        val url = "https://${getString(R.string.link_host)}/tea"
        findViewById<TextView>(R.id.url).text = url
        val button = findViewById<Button>(R.id.resolve)
        if (links != null) {
            findViewById<TextView>(R.id.mode).setText(R.string.live)
            findViewById<TextView>(R.id.info).setText(R.string.instructions)
            button.setText(R.string.resolve)
        }
        button.setOnClickListener {
            if (links == null) {
                route(buildJsonObject { put("screen", "product"); put("sku", "tea") })
            } else open(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        }
        open(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent) {
        val client = links ?: return
        if (intent.action != Intent.ACTION_VIEW) return
        lookup?.cancel()
        message.visibility = View.VISIBLE
        message.setText(R.string.loading)
        lookup = scope.launch {
            try {
                route(client.handleIntent(intent, getString(R.string.link_host))?.objects)
            } catch (_: ShortifyException) {
                message.setText(R.string.unavailable)
            }
        }
    }

    private fun route(objects: JsonObject?) {
        // Only open a known product. Check access separately for private content.
        val known = objects?.get("screen") == JsonPrimitive("product") && objects["sku"] == JsonPrimitive("tea")
        message.visibility = View.VISIBLE
        message.setText(if (known) R.string.product else R.string.unavailable)
    }

    override fun onDestroy() {
        scope.cancel()
        links?.close()
        super.onDestroy()
    }
}
