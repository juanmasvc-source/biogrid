package com.gridmakers.biogrid;

import android.Manifest;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;

/**
 * What the background geolocation plugin does not give (ADR-0007): a timer that
 * depends neither on movement nor on the web view's timers, a wake lock so that
 * it runs with the screen off, and the notification permission.
 *
 * <p>The foreground service and its notification belong to that plugin; this one
 * only runs while the web code keeps it started. It never logs a position.
 */
@CapacitorPlugin(
    name = "ShiftHeartbeat",
    permissions = {
        @Permission(
            alias = "location",
            strings = { Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION }
        ),
        @Permission(alias = "notifications", strings = { Manifest.permission.POST_NOTIFICATIONS })
    }
)
public class ShiftHeartbeatPlugin extends Plugin {

    /** The channel the background geolocation plugin creates for its notification. */
    private static final String NOTIFICATION_CHANNEL = "com.equimaps.capacitor_background_geolocation";
    private static final long MIN_INTERVAL_MS = 5_000;
    /** A position this recent is as good as a new one. */
    private static final long MAX_AGE_MS = 30_000;
    private static final long FIX_TIMEOUT_MS = 20_000;

    // Everything below is touched only on the main thread.
    private final Handler handler = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock wakeLock;
    private long intervalMs;
    private boolean running;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            // With a timeout, so it cannot outlive the ticks by much.
            wakeLock.acquire(intervalMs * 3);
            beat();
            handler.postDelayed(this, intervalMs);
        }
    };

    /** Asks for what sharing in the background needs and reports what was granted. */
    @PluginMethod
    public void prepare(PluginCall call) {
        boolean askNotifications =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && getPermissionState("notifications") != PermissionState.GRANTED;
        if (hasPreciseLocation() && !askNotifications) {
            resolvePrepared(call);
            return;
        }
        String[] aliases = askNotifications ? new String[] { "location", "notifications" } : new String[] { "location" };
        requestPermissionForAliases(aliases, call, "prepared");
    }

    @PermissionCallback
    private void prepared(PluginCall call) {
        resolvePrepared(call);
    }

    private void resolvePrepared(PluginCall call) {
        JSObject result = new JSObject();
        result.put("location", hasPreciseLocation());
        result.put("notifications", canShowNotification());
        call.resolve(result);
    }

    /** Emits "beat" at once and then every {@code intervalMs}. */
    @PluginMethod
    public void start(PluginCall call) {
        Integer requested = call.getInt("intervalMs");
        if (requested == null || requested < MIN_INTERVAL_MS) {
            call.reject("intervalMs is too short.");
            return;
        }
        handler.post(() -> {
            if (wakeLock == null) {
                PowerManager power = (PowerManager) getContext().getSystemService(Context.POWER_SERVICE);
                wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "BioGrid:shiftHeartbeat");
                wakeLock.setReferenceCounted(false);
            }
            intervalMs = requested;
            running = true;
            handler.removeCallbacks(tick);
            tick.run();
            call.resolve();
        });
    }

    /** Safe to call when not running; tells whether it was. */
    @PluginMethod
    public void stop(PluginCall call) {
        handler.post(() -> {
            JSObject result = new JSObject();
            result.put("wasRunning", running);
            stopBeating();
            call.resolve(result);
        });
    }

    @Override
    protected void handleOnDestroy() {
        handler.post(this::stopBeating);
        super.handleOnDestroy();
    }

    private void stopBeating() {
        running = false;
        handler.removeCallbacks(tick);
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
    }

    /** Asks the phone where it is now, so that a phone lying still reports too. */
    private void beat() {
        if (!hasPreciseLocation()) {
            emitProblem("denied");
            return;
        }
        LocationManager manager = (LocationManager) getContext().getSystemService(Context.LOCATION_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !manager.isLocationEnabled()) {
            emitProblem("unavailable");
            return;
        }
        CurrentLocationRequest request = new CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(MAX_AGE_MS)
            .setDurationMillis(FIX_TIMEOUT_MS)
            .build();
        try {
            LocationServices.getFusedLocationProviderClient(getContext())
                .getCurrentLocation(request, null)
                .addOnCompleteListener(task -> {
                    if (!running) return;
                    Location location = task.isSuccessful() ? task.getResult() : null;
                    if (location == null) {
                        emitProblem("unavailable");
                        return;
                    }
                    JSObject data = new JSObject();
                    data.put("latitude", location.getLatitude());
                    data.put("longitude", location.getLongitude());
                    notifyListeners("beat", data);
                });
        } catch (SecurityException exception) {
            emitProblem("denied");
        }
    }

    private void emitProblem(String problem) {
        JSObject data = new JSObject();
        data.put("problem", problem);
        notifyListeners("beat", data);
    }

    private boolean hasPreciseLocation() {
        return getContext().checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    private boolean canShowNotification() {
        NotificationManager manager = (NotificationManager) getContext().getSystemService(Context.NOTIFICATION_SERVICE);
        if (!manager.areNotificationsEnabled()) return false;
        NotificationChannel channel = manager.getNotificationChannel(NOTIFICATION_CHANNEL);
        return channel == null || channel.getImportance() != NotificationManager.IMPORTANCE_NONE;
    }
}
