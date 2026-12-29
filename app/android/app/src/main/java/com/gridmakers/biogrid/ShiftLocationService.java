package com.gridmakers.biogrid;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Shares the location while on shift, without any web code (ADR-0007): every
 * {@link #INTERVAL_MS} it asks Android for the position and sends it. It stops
 * when told to, when the app is closed from recents, and when the server says
 * that the shift is over.
 *
 * <p>Positions and tokens stay in memory: never log them, store them, or put them
 * in an intent. Everything here runs on the main thread except the requests.
 */
public class ShiftLocationService extends Service {

    interface Listener {
        /** shared, send_failed, denied, unavailable, or ended. */
        void onStatus(String status);
    }

    static final String CHANNEL_ID = "shift_location";
    private static final int NOTIFICATION_ID = 1;
    private static final long INTERVAL_MS = 30_000;
    /** A position this recent is as good as a new one. */
    private static final long MAX_AGE_MS = 30_000;
    private static final long FIX_TIMEOUT_MS = 20_000;
    /** The connection timeouts do not cover everything, such as a stalled DNS. */
    private static final long SEND_DEADLINE_MS = 20_000;

    static Listener listener;
    /** Handed over in memory, because an intent leaves the process. */
    private static ReportApi next;
    private static ShiftLocationService current;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService network = Executors.newCachedThreadPool();
    private final ShiftDiagnostics diagnostics = ShiftDiagnostics.INSTANCE;
    private PowerManager.WakeLock wakeLock;
    private int lastStartId;
    /** Null while not sharing. */
    private ReportApi api;
    private Send sending;

    private final class Send {

        final ReportApi with = api;
        final long startedAt = SystemClock.elapsedRealtime();
        final int counted = diagnostics.sendStarted();
        final String statusWhenSent;

        Send(String statusWhenSent) {
            this.statusWhenSent = statusWhenSent;
        }
    }

    /** Only with the app on screen; throws when Android does not allow it. */
    static void start(Context context, ReportApi api) {
        next = api;
        try {
            // Not startForegroundService: stopping before it is promoted, as when
            // the shift is turned off at once, would crash the app.
            context.startService(new Intent(context, ShiftLocationService.class));
        } catch (RuntimeException exception) {
            next = null;
            throw exception;
        }
    }

    static void stop(Context context) {
        next = null;
        if (current != null) current.stopSharing();
        context.stopService(new Intent(context, ShiftLocationService.class));
    }

    static boolean isSharing() {
        return current != null && current.api != null;
    }

    static void createChannel(Context context) {
        NotificationChannel channel = new NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.shift_location_channel),
            NotificationManager.IMPORTANCE_LOW
        );
        channel.setShowBadge(false);
        context.getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    @Override
    public void onCreate() {
        super.onCreate();
        current = this;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        lastStartId = startId;
        ReportApi given = next;
        next = null;
        if (given == null) {
            if (api == null) stopSelf(startId);
            return START_NOT_STICKY;
        }
        stopSharing();
        try {
            createChannel(this);
            int type = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ? ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION : 0;
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification(), type);
        } catch (RuntimeException exception) {
            // Without the notification nothing is shared.
            given.close();
            emit("unavailable");
            stopSelf(startId);
            return START_NOT_STICKY;
        }
        if (wakeLock == null) {
            PowerManager power = getSystemService(PowerManager.class);
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "BioGrid:shiftLocation");
            wakeLock.setReferenceCounted(false);
        }
        api = given;
        tick.run();
        // The tokens are only in memory, so Android must not restart it without them.
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        stopSharing();
        network.shutdown();
        if (current == this) current = null;
        super.onDestroy();
    }

    private Notification notification() {
        Intent open = new Intent(this, MainActivity.class)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return new NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_biogrid)
            .setColor(0xFF0F8A4C)
            .setContentTitle(getString(R.string.shift_location_title))
            .setContentText(getString(R.string.shift_location_text))
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build();
    }

    /** Forgets the tokens and cuts any request. Safe to call when not sharing. */
    private void stopSharing() {
        handler.removeCallbacksAndMessages(null);
        if (sending != null) finish(sending, null, "DETENIDO");
        if (api != null) network.execute(api.close());
        api = null;
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
    }

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            // With a timeout, so it cannot outlive the ticks by much.
            wakeLock.acquire(INTERVAL_MS * 3);
            diagnostics.tick();
            handler.postDelayed(this, INTERVAL_MS);
            locate();
        }
    };

    /** Asks the phone where it is now, so that a phone lying still reports too. */
    private void locate() {
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            withoutPosition("denied", "denied");
            return;
        }
        LocationManager manager = getSystemService(LocationManager.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !manager.isLocationEnabled()) {
            withoutPosition("unavailable", "location_off");
            return;
        }
        CurrentLocationRequest request = new CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(MAX_AGE_MS)
            .setDurationMillis(FIX_TIMEOUT_MS)
            .build();
        ReportApi asked = api;
        try {
            LocationServices.getFusedLocationProviderClient(this)
                .getCurrentLocation(request, null)
                .addOnCompleteListener(task -> {
                    // Stopped, or started again, while waiting.
                    if (api != asked) return;
                    Location location = task.isSuccessful() ? task.getResult() : null;
                    if (location == null) {
                        withoutPosition("unavailable", failureReason(task.getException()));
                        return;
                    }
                    diagnostics.fix();
                    send(location.getLatitude(), location.getLongitude(), "shared");
                });
        } catch (SecurityException exception) {
            withoutPosition("denied", "SecurityException");
        }
    }

    /** A code, never the message of the exception. */
    private static String failureReason(Exception exception) {
        if (exception == null) return "no_position";
        if (exception instanceof ApiException) return "ApiException " + ((ApiException) exception).getStatusCode();
        return exception.getClass().getSimpleName();
    }

    private void withoutPosition(String status, String reason) {
        diagnostics.noFix(reason);
        emit(status);
        // Still asks whether the shift goes on: nothing else would notice its end.
        send(null, null, status);
    }

    private void send(Double latitude, Double longitude, String statusWhenSent) {
        if (sending != null) {
            diagnostics.skipped();
            return;
        }
        Send send = new Send(statusWhenSent);
        sending = send;
        network.execute(() -> {
            ReportApi.Result result = send.with.report(latitude, longitude);
            handler.post(() -> finish(send, result, result.code));
        });
        handler.postDelayed(
            () -> {
                if (sending != send) return;
                network.execute(send.with.abort());
                finish(send, null, "TIEMPO_AGOTADO");
                emit("send_failed");
            },
            SEND_DEADLINE_MS
        );
    }

    /** {@code result} is null when nobody waits for the answer any more. */
    private void finish(Send send, ReportApi.Result result, String code) {
        // Already given up.
        if (sending != send) return;
        sending = null;
        diagnostics.sendFinished(send.counted, SystemClock.elapsedRealtime() - send.startedAt, code);
        if (result == null) return;
        switch (result.outcome) {
            case SENT:
                emit(send.statusWhenSent);
                break;
            case FAILED:
                emit("send_failed");
                break;
            case ENDED:
                stopSharing();
                emit("ended");
                // Unless it was started again meanwhile.
                stopSelf(lastStartId);
                break;
        }
    }

    private static void emit(String status) {
        if (listener != null) listener.onStatus(status);
    }
}
