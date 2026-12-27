package com.shortifynative

import com.facebook.react.BaseReactPackage
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import com.facebook.react.module.model.ReactModuleInfo
import com.facebook.react.module.model.ReactModuleInfoProvider
import com.shortify.sdk.playAttribution
import com.shortify.sdk.AndroidAnalyticsStorage
import android.app.Application
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

private const val NAME = "ShortifyPlay"

class PlayPackage : BaseReactPackage() {
  override fun getModule(name: String, context: ReactApplicationContext) =
    if (name == NAME) PlayModule(context) else null

  override fun getReactModuleInfoProvider() = ReactModuleInfoProvider {
    mapOf(NAME to ReactModuleInfo(NAME, PlayModule::class.java.name, false, false, false, false))
  }
}

class PlayModule(context: ReactApplicationContext) : ReactContextBaseJavaModule(context) {
  private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
  override fun getName() = NAME

  private val opens by lazy {
    AndroidAnalyticsStorage(reactApplicationContext.applicationContext as Application)
  }

  @ReactMethod
  fun randomUUID(promise: Promise) {
    promise.resolve(UUID.randomUUID().toString())
  }

  @ReactMethod
  fun read(key: String, promise: Promise) {
    scope.launch {
      try { promise.resolve(opens.read(key)) }
      catch (_: Exception) { promise.reject("storage", "Could not read app analytics") }
    }
  }

  @ReactMethod
  fun replace(key: String, value: String?, promise: Promise) {
    scope.launch {
      try { opens.replace(key, value); promise.resolve(null) }
      catch (_: Exception) { promise.reject("storage", "Could not save app analytics") }
    }
  }

  @ReactMethod
  fun attributionId(promise: Promise) {
    scope.launch {
      promise.resolve(playAttribution(reactApplicationContext)?.attributionId)
    }
  }

  override fun invalidate() {
    scope.cancel()
    super.invalidate()
  }
}
