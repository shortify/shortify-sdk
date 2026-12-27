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
import com.shortify.sdk.Shortify
import com.shortify.sdk.Consent
import com.shortify.sdk.AnalyticsOptions
import com.shortify.sdk.AnalyticsState
import com.shortify.sdk.AndroidAppAnalytics
import com.shortify.sdk.ShortifyException
import com.shortify.sdk.handleIntent
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

// The test observer belongs to the process. Rotation never creates another writer.
class SampleApplication : Application() {
    private val settings by lazy { getSharedPreferences("sample", MODE_PRIVATE) }
    private val permissionKey get() = "opens-test-" + getString(R.string.analytics_app_id)
    var consent: Consent
        get() = when (settings.getString(permissionKey, null)) {
            "GRANTED" -> Consent.GRANTED
            "DENIED" -> Consent.DENIED
            else -> Consent.UNKNOWN
        }
        set(value) { settings.edit().putString(permissionKey, value.name).apply() }
    var opens: AndroidAppAnalytics? = null
        private set

    override fun onCreate() {
        super.onCreate()
        val id = getString(R.string.analytics_app_id)
        val key = getString(R.string.app_key)
        if (id.isBlank() || key.endsWith("_replace_me")) return
        // This app lacks trusted first-launch evidence. Leave initialRun unknown.
        opens = Shortify.initialize(this, id, key, ShortifyConfig(environment = "test"),
            AnalyticsOptions(autoTrackOpens = true, consent = consent))
    }
}

class MainActivity : Activity() {
    private val scope = MainScope()
    private var lookup: Job? = null
    private var observation: AutoCloseable? = null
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
            val delivery = findViewById<TextView>(R.id.delivery)
            delivery.visibility = View.VISIBLE
            observation = analytics.observeStatus { status ->
                val allowed = sample.consent == Consent.GRANTED
                allow.isEnabled = status.state != AnalyticsState.CLEAR_FAILED
                allow.setText(if (allowed) R.string.retry_opens else R.string.allow_opens)
                delivery.text = getString(R.string.delivery, status.state.name.lowercase().replace('_', ' '),
                    status.lastAcceptedSequence?.toString() ?: "—")
            }
            allow.setOnClickListener {
                if (sample.consent == Consent.GRANTED) analytics.retry()
                else {
                    sample.consent = Consent.GRANTED
                    analytics.setConsent(Consent.GRANTED)
                }
            }
            clear.setOnClickListener {
                sample.consent = Consent.DENIED
                allow.isEnabled = false
                analytics.setConsent(Consent.DENIED).whenComplete { ok, _ ->
                    runOnUiThread {
                        allow.isEnabled = ok == true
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
        observation?.close()
        scope.cancel()
        links?.close()
        super.onDestroy()
    }
}
