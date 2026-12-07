package de.kissenpost.core;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.os.Build;
import android.provider.Settings;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

import java.util.Map;

/**
 * Empfängt das Wecksignal des Relays. Es enthält nie Inhalte, nur "es gibt etwas Neues" und ob es
 * dringend ist. Die Mitteilung wird hier direkt angezeigt, ohne dass die App starten muss.
 * Inhalte holt die App erst nach dem Öffnen, verschlüsselt vom eigenen Relay.
 */
public class KpMessagingService extends FirebaseMessagingService {
    static final String CHANNEL_URGENT = "kp_notruf_v1";
    static final String CHANNEL_NORMAL = "kp_nachricht_v1";

    @Override
    public void onMessageReceived(RemoteMessage message) {
        Map<String, String> data = message.getData();
        if (!"1".equals(data.get("n"))) {
            return;
        }
        boolean urgent = "1".equals(data.get("u"));
        show(this, urgent);
    }

    @Override
    public void onNewToken(String token) {
        // Die App fragt das Token bei jedem Start ab und meldet es dem Relay (pushRegister).
    }

    static void ensureChannels(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return;
        }
        NotificationManager nm = context.getSystemService(NotificationManager.class);
        if (nm == null) {
            return;
        }
        if (nm.getNotificationChannel(CHANNEL_URGENT) == null) {
            NotificationChannel urgent = new NotificationChannel(CHANNEL_URGENT, "Notruf", NotificationManager.IMPORTANCE_HIGH);
            urgent.setDescription("Notrufe aus dem Pflegekreis");
            urgent.enableVibration(true);
            urgent.setVibrationPattern(new long[] {0, 600, 250, 600, 250, 900});
            // Über den Wecker-Kanal: klingt auch, wenn das Handy auf lautlos steht
            urgent.setSound(Settings.System.DEFAULT_ALARM_ALERT_URI,
                    new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build());
            urgent.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            nm.createNotificationChannel(urgent);
        }
        if (nm.getNotificationChannel(CHANNEL_NORMAL) == null) {
            NotificationChannel normal = new NotificationChannel(CHANNEL_NORMAL, "Nachrichten und Bitten", NotificationManager.IMPORTANCE_DEFAULT);
            normal.setDescription("Neues aus dem Pflegekreis");
            nm.createNotificationChannel(normal);
        }
    }

    static void show(Context context, boolean urgent) {
        ensureChannels(context);
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) {
            return;
        }
        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        PendingIntent open = null;
        if (launch != null) {
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            open = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        }
        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, urgent ? CHANNEL_URGENT : CHANNEL_NORMAL)
                : new Notification.Builder(context);
        b.setSmallIcon(context.getApplicationInfo().icon)
                .setContentTitle("Kissenpost")
                // Bewusst ohne Inhalt: Auf dem Sperrbildschirm steht nie, worum es geht
                .setContentText(urgent ? "Notruf im Pflegekreis" : "Neues im Pflegekreis")
                .setAutoCancel(true)
                .setWhen(System.currentTimeMillis())
                .setShowWhen(true)
                .setCategory(urgent ? Notification.CATEGORY_ALARM : Notification.CATEGORY_MESSAGE)
                .setVisibility(Notification.VISIBILITY_PUBLIC);
        if (open != null) {
            b.setContentIntent(open);
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            b.setPriority(urgent ? Notification.PRIORITY_MAX : Notification.PRIORITY_DEFAULT);
            b.setDefaults(Notification.DEFAULT_ALL);
        }
        // Ein Notruf meldet sich jedes Mal neu, normale Hinweise fassen sich zu einem zusammen
        nm.notify(urgent ? 1 : 2, b.build());
    }
}
