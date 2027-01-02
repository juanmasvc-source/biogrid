package com.gridmakers.biogrid;

import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.PowerManager;
import android.service.notification.StatusBarNotification;
import androidx.core.app.NotificationCompat;
import java.util.ArrayDeque;
import java.util.Deque;

/**
 * The notification of an open offer (ADR-0008). Its text says nothing about the
 * pickup. Called from several threads.
 */
final class OfferNotifications {

    /** Android freezes the sound of a channel: changing it needs another id. */
    private static final String CHANNEL_ID = "offers_2";
    /** Its sound was a resource number, which another build may give to something else. */
    private static final String OLD_CHANNEL_ID = "offers";
    private static final int NOTIFICATION_ID = 2;
    private static final int REMEMBERED = 20;
    /** As in the app (offerAlert.ts). The last pause completes the 3 s of the chime. */
    private static final long[] VIBRATION_MS = { 0, 700, 200, 700, 1_400 };

    /** The app is on screen, where it rings by itself. */
    static volatile boolean appVisible;
    /** Offers already over, in case the message that opens one arrives later. */
    private static final Deque<String> closed = new ArrayDeque<>();

    private OfferNotifications() {}

    static void createChannel(Context context) {
        NotificationChannel channel = new NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.offer_channel),
            NotificationManager.IMPORTANCE_HIGH
        );
        // By name, never by R.raw: the channel keeps this address through updates of the
        // app. res/raw/keep.xml stops the build from removing the file.
        Uri chime = Uri.parse(
            ContentResolver.SCHEME_ANDROID_RESOURCE + "://" + context.getPackageName() + "/raw/offer_chime"
        );
        channel.setSound(
            chime,
            new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
        );
        channel.enableVibration(true);
        channel.setVibrationPattern(VIBRATION_MS);
        channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        manager(context).deleteNotificationChannel(OLD_CHANNEL_ID);
        manager(context).createNotificationChannel(channel);
    }

    /** False when the person blocked all notifications, or silenced these. */
    static boolean canAlert(Context context) {
        if (!manager(context).areNotificationsEnabled()) return false;
        NotificationChannel channel = manager(context).getNotificationChannel(CHANNEL_ID);
        return channel == null || channel.getImportance() >= NotificationManager.IMPORTANCE_DEFAULT;
    }

    static synchronized void show(Context context, String offerId, long openForMs) {
        if (appVisible || closed.contains(offerId)) return;
        createChannel(context);
        // A recycler has one offer at a time, so any other one is over.
        removeAll(context);

        Intent open = new Intent(context, MainActivity.class)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent openOffer = PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE);
        NotificationCompat.Builder builder = new NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_biogrid)
            .setColor(0xFF0F8A4C)
            .setContentTitle(context.getString(R.string.offer_title))
            .setContentText(context.getString(R.string.offer_text))
            .setContentIntent(openOffer)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setAutoCancel(true)
            .setTimeoutAfter(openForMs);
        // Keeps the floating window on screen until the offer is over. Android only
        // opens the activity by itself when the phone is locked or its screen is off,
        // which would remove the notification behind the lock: never ask for it then.
        if (isInUse(context)) builder.setFullScreenIntent(openOffer, true);
        Notification notification = builder.build();
        // Repeats the sound and the vibration until it is opened or removed.
        notification.flags |= Notification.FLAG_INSISTENT;
        manager(context).notify(offerId, NOTIFICATION_ID, notification);
    }

    /** The screen is on and the phone is not locked. */
    private static boolean isInUse(Context context) {
        return context.getSystemService(PowerManager.class).isInteractive()
            && !context.getSystemService(KeyguardManager.class).isKeyguardLocked();
    }

    /** The offer was answered, cancelled, or ran out. */
    static synchronized void close(Context context, String offerId) {
        if (!closed.contains(offerId)) closed.addLast(offerId);
        if (closed.size() > REMEMBERED) closed.removeFirst();
        manager(context).cancel(offerId, NOTIFICATION_ID);
    }

    static synchronized void removeAll(Context context) {
        for (StatusBarNotification shown : manager(context).getActiveNotifications()) {
            if (shown.getId() == NOTIFICATION_ID) manager(context).cancel(shown.getTag(), NOTIFICATION_ID);
        }
    }

    private static NotificationManager manager(Context context) {
        return context.getSystemService(NotificationManager.class);
    }
}
