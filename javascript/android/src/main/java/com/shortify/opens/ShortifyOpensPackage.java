package com.shortify.opens;

import android.os.Build;
import android.util.AtomicFile;
import com.facebook.react.ReactPackage;
import com.facebook.react.bridge.*;
import com.facebook.react.uimanager.ViewManager;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;

public final class ShortifyOpensPackage implements ReactPackage {
    @Override public List<NativeModule> createNativeModules(ReactApplicationContext context) {
        return Collections.singletonList(new Opens(context));
    }
    @Override public List<ViewManager> createViewManagers(ReactApplicationContext context) {
        return Collections.emptyList();
    }

    public static final class Opens extends ReactContextBaseJavaModule {
        Opens(ReactApplicationContext context) { super(context); }
        @Override public String getName() { return "ShortifyOpens"; }
        @Override public Map<String, Object> getConstants() {
            Map<String, Object> values = new HashMap<>();
            ReactApplicationContext app = getReactApplicationContext();
            try {
                values.put("appVersion", app.getPackageManager().getPackageInfo(app.getPackageName(), 0).versionName);
                values.put("osMajor", Integer.parseInt(Build.VERSION.RELEASE.split("\\.")[0]));
            } catch (Exception ignored) { /* Both fields are optional. */ }
            return values;
        }
        private AtomicFile file(String key) throws Exception {
            byte[] bytes = MessageDigest.getInstance("SHA-256").digest(key.getBytes(StandardCharsets.UTF_8));
            StringBuilder name = new StringBuilder("shortify-opens-");
            for (byte b : bytes) name.append(String.format(Locale.ROOT, "%02x", b & 255));
            return new AtomicFile(new File(getReactApplicationContext().getNoBackupFilesDir(), name + ".json"));
        }
        @ReactMethod public void randomUUID(Promise promise) {
            promise.resolve(UUID.randomUUID().toString());
        }
        @ReactMethod public synchronized void read(String key, Promise promise) {
            try {
                AtomicFile file = file(key);
                File base = file.getBaseFile();
                if (!base.exists() && !new File(base + ".bak").exists()) { promise.resolve(null); return; }
                promise.resolve(StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(file.readFully())).toString());
            } catch (Exception error) { promise.reject("storage", "Could not read app analytics"); }
        }
        @ReactMethod public synchronized void replace(String key, String value, Promise promise) {
            try {
                AtomicFile file = file(key);
                if (value == null) {
                    file.delete();
                    for (String suffix : new String[]{"", ".bak", ".new"}) {
                        if (new File(file.getBaseFile() + suffix).exists()) throw new java.io.IOException();
                    }
                } else {
                    byte[] data = value.getBytes(StandardCharsets.UTF_8);
                    FileOutputStream stream = file.startWrite();
                    try { stream.write(data); file.finishWrite(stream); }
                    catch (Exception e) { file.failWrite(stream); throw e; }
                    if (!Arrays.equals(data, file.readFully())) throw new java.io.IOException();
                }
                promise.resolve(null);
            } catch (Exception error) { promise.reject("storage", "Could not save app analytics"); }
        }
    }
}
