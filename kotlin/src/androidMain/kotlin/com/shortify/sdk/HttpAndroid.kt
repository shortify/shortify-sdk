package com.shortify.sdk

import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp

internal actual val nativePlatform: String? = "android"

internal actual fun defaultClient(): HttpClient = HttpClient(OkHttp) {
    configureTransport()
    engine {
        config {
            followRedirects(false)
            followSslRedirects(false)
            retryOnConnectionFailure(false)
        }
    }
}
