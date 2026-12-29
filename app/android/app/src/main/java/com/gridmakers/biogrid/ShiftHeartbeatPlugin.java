package com.gridmakers.biogrid;

import android.Manifest;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.webkit.WebView;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import java.util.HashMap;
import java.util.Map;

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

    // TEMPORARY diagnostics (ADR-0007): what happened while the app was hidden.
    // Counts, times and reason codes only, never a position.
    private boolean hidden;
    private long hiddenSince;
    private long hiddenMs;
    private long shownAt;
    private long countingSince = System.currentTimeMillis();
    private int ticks;
    private long lastTickAt;
    private int fixes;
    private long lastFixAt;
    private final Map<String, Integer> failures = new HashMap<>();
    private long lastFailureAt;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            // With a timeout, so it cannot outlive the ticks by much.
            wakeLock.acquire(intervalMs * 3);
            if (hidden) {
                ticks++;
                lastTickAt = System.currentTimeMillis();
            }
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

    /** What was counted while the app was hidden. */
    @PluginMethod
    public void diagnostics(PluginCall call) {
        handler.post(() -> {
            JSObject reasons = new JSObject();
            for (Map.Entry<String, Integer> failure : failures.entrySet()) {
                reasons.put(failure.getKey(), failure.getValue().intValue());
            }
            PowerManager power = (PowerManager) getContext().getSystemService(Context.POWER_SERVICE);
            PackageInfo webView = WebView.getCurrentWebViewPackage();
            JSObject result = new JSObject();
            result.put("since", countingSince);
            result.put("hiddenMs", hiddenMs + (hidden ? SystemClock.elapsedRealtime() - hiddenSince : 0));
            result.put("shownAt", shownAt);
            result.put("ticks", ticks);
            result.put("lastTickAt", lastTickAt);
            result.put("fixes", fixes);
            result.put("lastFixAt", lastFixAt);
            result.put("failures", reasons);
            result.put("lastFailureAt", lastFailureAt);
            result.put("android", Build.VERSION.RELEASE);
            result.put("webView", webView == null ? "?" : webView.versionName);
            result.put("batterySaver", power.isPowerSaveMode());
            result.put("batteryUnrestricted", power.isIgnoringBatteryOptimizations(getContext().getPackageName()));
            call.resolve(result);
        });
    }

    @PluginMethod
    public void resetDiagnostics(PluginCall call) {
        handler.post(() -> {
            countingSince = System.currentTimeMillis();
            hiddenSince = SystemClock.elapsedRealtime();
            hiddenMs = 0;
            shownAt = 0;
            ticks = 0;
            lastTickAt = 0;
            fixes = 0;
            lastFixAt = 0;
            failures.clear();
            lastFailureAt = 0;
            call.resolve();
        });
    }

    @Override
    protected void handleOnStop() {
        super.handleOnStop();
        hidden = true;
        hiddenSince = SystemClock.elapsedRealtime();
    }

    @Override
    protected void handleOnStart() {
        super.handleOnStart();
        if (!hidden) return;
        hidden = false;
        hiddenMs += SystemClock.elapsedRealtime() - hiddenSince;
        shownAt = System.currentTimeMillis();
    }

    private void countFailure(String reason) {
        if (!hidden) return;
        failures.merge(reason, 1, Integer::sum);
        lastFailureAt = System.currentTimeMillis();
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
            emitProblem("denied", "denied");
            return;
        }
        LocationManager manager = (LocationManager) getContext().getSystemService(Context.LOCATION_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !manager.isLocationEnabled()) {
            emitProblem("unavailable", "location_off");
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
                        emitProblem("unavailable", failureReason(task.getException()));
                        return;
                    }
                    if (hidden) {
                        fixes++;
                        lastFixAt = System.currentTimeMillis();
                    }
                    JSObject data = new JSObject();
                    data.put("latitude", location.getLatitude());
                    data.put("longitude", location.getLongitude());
                    emitBeat(data);
                });
        } catch (SecurityException exception) {
            emitProblem("denied", "SecurityException");
        }
    }

    /** A code, never the message of the exception. */
    private static String failureReason(Exception exception) {
        if (exception == null) return "no_position";
        if (exception instanceof ApiException) return "ApiException " + ((ApiException) exception).getStatusCode();
        return exception.getClass().getSimpleName();
    }

    private void emitProblem(String problem, String reason) {
        countFailure(reason);
        JSObject data = new JSObject();
        data.put("problem", problem);
        emitBeat(data);
    }

    private void emitBeat(JSObject data) {
        data.put("at", System.currentTimeMillis());
        data.put("hidden", hidden);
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
