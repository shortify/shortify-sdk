package com.shortify.sdk

import io.ktor.client.HttpClient
import io.ktor.client.engine.darwin.Darwin

internal actual val nativePlatform: String? = "ios"

internal actual fun defaultClient(): HttpClient = HttpClient(Darwin) {
    configureTransport()
}
