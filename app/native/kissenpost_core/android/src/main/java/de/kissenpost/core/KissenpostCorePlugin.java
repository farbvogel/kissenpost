package de.kissenpost.core;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessaging;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Speicherort und Schlüsselspeicher für Kissenpost.
 *
 * Der Schlüssel für den verschlüsselten App-Speicher wird mit einem AES-Schlüssel aus dem
 * Android Keystore verpackt (AES-256-GCM). Der Keystore-Schlüssel verlässt das Gerät nie
 * und lässt sich nicht auslesen. Die App ist von Backups ausgeschlossen (allowBackup=false).
 */
public class KissenpostCorePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware, io.flutter.plugin.common.PluginRegistry.ActivityResultListener {
    private static final String ALIAS = "kissenpost_storage_v1";
    private static final String PREFS = "kissenpost_keys";
    private static final String ENTRY = "storage_key";

    private MethodChannel channel;
    private Context context;
    private Activity activity;

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
        binding.addActivityResultListener(this);
        protectScreen();
    }

    private static final int REQUEST_SAVE = 4712;
    private static final int REQUEST_PICK = 4713;
    /** Größte Datei, die eingelesen wird (Sicherungen sind viel kleiner). */
    private static final int MAX_PICK_BYTES = 64 * 1024 * 1024;
    private MethodChannel.Result pendingFile;
    private byte[] pendingData;

    private void saveFile(String name, byte[] data, MethodChannel.Result result) {
        if (activity == null || pendingFile != null) {
            result.success(false);
            return;
        }
        android.content.Intent intent = new android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT);
        intent.addCategory(android.content.Intent.CATEGORY_OPENABLE);
        intent.setType("application/octet-stream");
        intent.putExtra(android.content.Intent.EXTRA_TITLE, name);
        pendingFile = result;
        pendingData = data;
        try {
            activity.startActivityForResult(intent, REQUEST_SAVE);
        } catch (RuntimeException e) {
            pendingFile = null;
            pendingData = null;
            result.success(false);
        }
    }

    private void pickFile(MethodChannel.Result result) {
        if (activity == null || pendingFile != null) {
            result.success(null);
            return;
        }
        android.content.Intent intent = new android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(android.content.Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        pendingFile = result;
        try {
            activity.startActivityForResult(intent, REQUEST_PICK);
        } catch (RuntimeException e) {
            pendingFile = null;
            result.success(null);
        }
    }

    @Override
    public boolean onActivityResult(int requestCode, int resultCode, android.content.Intent data) {
        if (requestCode != REQUEST_SAVE && requestCode != REQUEST_PICK) {
            return false;
        }
        MethodChannel.Result result = pendingFile;
        byte[] bytes = pendingData;
        pendingFile = null;
        pendingData = null;
        if (result == null) {
            return true;
        }
        android.net.Uri uri = resultCode == Activity.RESULT_OK && data != null ? data.getData() : null;
        if (requestCode == REQUEST_SAVE) {
            boolean ok = false;
            if (uri != null && bytes != null) {
                try (java.io.OutputStream out = context.getContentResolver().openOutputStream(uri)) {
                    if (out != null) {
                        out.write(bytes);
                        ok = true;
                    }
                } catch (java.io.IOException | RuntimeException e) {
                    ok = false;
                }
            }
            result.success(ok);
        } else {
            byte[] read = null;
            if (uri != null) {
                try (java.io.InputStream in = context.getContentResolver().openInputStream(uri)) {
                    if (in != null) {
                        java.io.ByteArrayOutputStream buffer = new java.io.ByteArrayOutputStream();
                        byte[] chunk = new byte[65536];
                        int n;
                        boolean tooLarge = false;
                        while ((n = in.read(chunk)) > 0) {
                            buffer.write(chunk, 0, n);
                            if (buffer.size() > MAX_PICK_BYTES) {
                                tooLarge = true;
                                break;
                            }
                        }
                        if (!tooLarge) {
                            read = buffer.toByteArray();
                        }
                    }
                } catch (java.io.IOException | RuntimeException e) {
                    read = null;
                }
            }
            result.success(read);
        }
        return true;
    }

    /** Keine Bildschirmfotos, keine Aufzeichnung, kein Inhalt in der Übersicht der letzten Apps. */
    private void protectScreen() {
        if (activity != null && activity.getWindow() != null) {
            activity.getWindow().setFlags(
                    android.view.WindowManager.LayoutParams.FLAG_SECURE,
                    android.view.WindowManager.LayoutParams.FLAG_SECURE);
        }
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        activity = null;
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        activity = binding.getActivity();
        binding.addActivityResultListener(this);
        protectScreen();
    }

    @Override
    public void onDetachedFromActivity() {
        activity = null;
    }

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
                case "pushRegister":
                    pushRegister(result);
                    break;
                case "saveFile":
                    saveFile(call.<String>argument("name"), call.<byte[]>argument("data"), result);
                    break;
                case "pickFile":
                    pickFile(result);
                    break;
                case "biometricAvailable":
                    result.success(biometricAvailable());
                    break;
                case "authenticate":
                    authenticate(result);
                    break;
                case "clearNotifications":
                    NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
                    if (nm != null) {
                        nm.cancelAll();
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

    /**
     * Fragt (ab Android 13) nach der Erlaubnis für Mitteilungen und liefert das Push-Token.
     * Ohne Firebase-Konfiguration in der App: null, die App läuft dann ohne Push.
     */
    private void pushRegister(final MethodChannel.Result result) {
        KpMessagingService.ensureChannels(context);
        if (Build.VERSION.SDK_INT >= 33 && activity != null
                && activity.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(new String[] {"android.permission.POST_NOTIFICATIONS"}, 4711);
        }
        if (FirebaseApp.getApps(context).isEmpty()) {
            result.success(null);
            return;
        }
        FirebaseMessaging.getInstance().getToken().addOnCompleteListener(task -> {
            if (task.isSuccessful() && task.getResult() != null) {
                result.success(task.getResult());
            } else {
                result.success(null);
            }
        });
    }

    private boolean biometricAvailable() {
        if (Build.VERSION.SDK_INT < 29) {
            return false;
        }
        android.hardware.biometrics.BiometricManager bm = context.getSystemService(android.hardware.biometrics.BiometricManager.class);
        return bm != null && bm.canAuthenticate() == android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS;
    }

    /** Fingerabdruck oder Gesicht über den Dialog des Systems. Ergebnis: true nur bei Erfolg. */
    private void authenticate(final MethodChannel.Result result) {
        if (Build.VERSION.SDK_INT < 29 || activity == null || !biometricAvailable()) {
            result.success(false);
            return;
        }
        final boolean[] done = {false};
        java.util.concurrent.Executor executor = activity.getMainExecutor();
        android.hardware.biometrics.BiometricPrompt prompt = new android.hardware.biometrics.BiometricPrompt.Builder(activity)
                .setTitle("Kissenpost entsperren")
                .setNegativeButton("PIN eingeben", executor, (dialog, which) -> {
                    if (!done[0]) {
                        done[0] = true;
                        result.success(false);
                    }
                })
                .build();
        prompt.authenticate(new android.os.CancellationSignal(), executor, new android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
            @Override
            public void onAuthenticationSucceeded(android.hardware.biometrics.BiometricPrompt.AuthenticationResult r) {
                if (!done[0]) {
                    done[0] = true;
                    result.success(true);
                }
            }

            @Override
            public void onAuthenticationError(int code, CharSequence message) {
                if (!done[0]) {
                    done[0] = true;
                    result.success(false);
                }
            }
        });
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
