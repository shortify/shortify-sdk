package com.shortifynative

import com.facebook.react.BaseReactPackage
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import com.facebook.react.module.model.ReactModuleInfo
import com.facebook.react.module.model.ReactModuleInfoProvider
import com.shortify.sdk.playAttribution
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
