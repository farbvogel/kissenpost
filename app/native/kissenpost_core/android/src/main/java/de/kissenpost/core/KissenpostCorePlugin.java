package de.kissenpost.core;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Speicherort und Schlüsselspeicher für Kissenpost.
 *
 * Der Schlüssel für den verschlüsselten App-Speicher wird mit einem AES-Schlüssel aus dem
 * Android Keystore verpackt (AES-256-GCM). Der Keystore-Schlüssel verlässt das Gerät nie
 * und lässt sich nicht auslesen. Die App ist von Backups ausgeschlossen (allowBackup=false).
 */
public class KissenpostCorePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final String ALIAS = "kissenpost_storage_v1";
    private static final String PREFS = "kissenpost_keys";
    private static final String ENTRY = "storage_key";

    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "kissenpost/platform");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
        context = null;
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "dataDir":
                    result.success(context.getFilesDir().getAbsolutePath());
                    break;
                case "loadKey":
                    result.success(loadKey());
                    break;
                case "saveKey":
                    String key = call.argument("key");
                    if (key == null) {
                        result.error("invalid", "key fehlt", null);
                        return;
                    }
                    saveKey(key);
                    result.success(null);
                    break;
                case "deleteKey":
                    prefs().edit().remove(ENTRY).commit();
                    KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
                    ks.load(null);
                    if (ks.containsAlias(ALIAS)) {
                        ks.deleteEntry(ALIAS);
                    }
                    result.success(null);
                    break;
                default:
                    result.notImplemented();
            }
        } catch (Exception e) {
            // Keine Details nach außen: Fehlermeldungen könnten Schlüsselmaterial streifen
            result.error("keystore", e.getClass().getSimpleName(), null);
        }
    }

    private SharedPreferences prefs() {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private SecretKey wrappingKey() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (!ks.containsAlias(ALIAS)) {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build());
            generator.generateKey();
        }
        return (SecretKey) ks.getKey(ALIAS, null);
    }

    private void saveKey(String key) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey());
        byte[] iv = cipher.getIV();
        byte[] ct = cipher.doFinal(key.getBytes("UTF-8"));
        byte[] all = new byte[1 + iv.length + ct.length];
        all[0] = (byte) iv.length;
        System.arraycopy(iv, 0, all, 1, iv.length);
        System.arraycopy(ct, 0, all, 1 + iv.length, ct.length);
        if (!prefs().edit().putString(ENTRY, Base64.encodeToString(all, Base64.NO_WRAP)).commit()) {
            throw new IllegalStateException("speichern");
        }
    }

    private String loadKey() throws Exception {
        String stored = prefs().getString(ENTRY, null);
        if (stored == null) {
            return null;
        }
        byte[] all = Base64.decode(stored, Base64.NO_WRAP);
        int ivLen = all[0];
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, wrappingKey(), new GCMParameterSpec(128, all, 1, ivLen));
        byte[] plain = cipher.doFinal(all, 1 + ivLen, all.length - 1 - ivLen);
        return new String(plain, "UTF-8");
    }
}
