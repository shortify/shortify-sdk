package com.shortify.sdk

import kotlin.concurrent.atomics.AtomicReference
import kotlin.concurrent.atomics.ExperimentalAtomicApi

/** One process writer per normalized API origin, app, platform and environment.
 * Creating a second DeepLinks handle must not give it a new consent decision.
 */
@OptIn(ExperimentalAtomicApi::class)
internal object AnalyticsOwners {
    private class Entry(val client: DeepLinks, val storage: Any, val controller: Lazy<AutoCloseable>)
    private val owners = AtomicReference<Map<String, Entry>>(emptyMap())

    fun get(key: String, client: DeepLinks, storage: Any, create: (() -> Unit) -> AutoCloseable): AutoCloseable {
        while (true) {
            val snapshot = owners.load()
            snapshot[key]?.let {
                require(it.client.http.compatible(client.http) && it.storage === storage) {
                    "Conflicting app analytics configuration. Use one key, timeout and storage per app"
                }
                return it.controller.value
            }
            lateinit var entry: Entry
            entry = Entry(client, storage, lazy { create { release(key, entry) } })
            if (owners.compareAndSet(snapshot, snapshot + (key to entry))) {
                try { return entry.controller.value }
                catch (failure: Throwable) { release(key, entry); throw failure }
            }
        }
    }

    fun closeIfOwner(key: String, client: DeepLinks) {
        val entry = owners.load()[key] ?: return
        if (entry.client === client) entry.controller.value.close()
    }

    private fun release(key: String, entry: Entry) {
        while (true) {
            val snapshot = owners.load()
            if (snapshot[key] !== entry || owners.compareAndSet(snapshot, snapshot - key)) return
        }
    }
}
