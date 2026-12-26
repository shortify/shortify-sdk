package com.shortify.example

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.net.Uri
import android.view.View
import android.widget.Button
import android.widget.TextView
import com.shortify.sdk.DeepLinks
import com.shortify.sdk.ShortifyException
import com.shortify.sdk.handleIntent
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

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
