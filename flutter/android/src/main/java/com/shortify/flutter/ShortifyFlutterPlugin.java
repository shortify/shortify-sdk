package com.shortify.flutter;

import android.content.Context;
import android.os.Build;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.util.HashMap;
import java.util.Map;

public final class ShortifyFlutterPlugin implements FlutterPlugin {
    private MethodChannel channel;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        final Context context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "com.shortify/analytics");
        channel.setMethodCallHandler((call, result) -> {
            if (call.method.equals("directory")) {
                File root = context.getNoBackupFilesDir();
                if (root == null) result.error("storage", "Private storage unavailable", null);
                else result.success(new File(root, "ShortifyAnalytics").getAbsolutePath());
            } else if (call.method.equals("metadata")) {
                Map<String, Object> info = new HashMap<>();
                try {
                    info.put("appVersion", context.getPackageManager()
                        .getPackageInfo(context.getPackageName(), 0).versionName);
                    info.put("osMajor", Integer.parseInt(Build.VERSION.RELEASE.split("\\.")[0]));
                } catch (Exception ignored) { /* Both fields are optional. */ }
                result.success(info);
            } else {
                result.notImplemented();
            }
        });
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
    }
}
