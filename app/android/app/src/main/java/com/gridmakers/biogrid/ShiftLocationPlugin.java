package com.gridmakers.biogrid;

import android.Manifest;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;

/**
 * Lets the web code start and stop {@link ShiftLocationService} (ADR-0007). The
 * web code gets a status, never a position or the report token.
 */
@CapacitorPlugin(
    name = "ShiftLocation",
    permissions = {
        @Permission(
            alias = "location",
            strings = { Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION }
        ),
        @Permission(alias = "notifications", strings = { Manifest.permission.POST_NOTIFICATIONS })
    }
)
public class ShiftLocationPlugin extends Plugin {

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ShiftLocationService.Listener listener = (status) -> {
        JSObject data = new JSObject();
        data.put("status", status);
        notifyListeners("status", data);
    };

    @Override
    public void load() {
        ShiftLocationService.listener = listener;
    }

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

    /** Starts sharing, or starts again with a new session. Emits "status" from then on. */
    @PluginMethod
    public void start(PluginCall call) {
        String url = call.getString("url", "");
        String anonKey = call.getString("anonKey", "");
        String accessToken = call.getString("accessToken", "");
        if (!url.startsWith("https://") || anonKey.isEmpty() || accessToken.isEmpty()) {
            call.reject("url (https), anonKey and accessToken are required.");
            return;
        }
        handler.post(() -> {
            try {
                ShiftLocationService.start(getContext(), new ReportApi(url, anonKey, accessToken));
                call.resolve();
            } catch (RuntimeException exception) {
                // Android refuses it when the app is no longer on screen.
                call.reject("The location service could not start.");
            }
        });
    }

    /** Safe to call when not sharing. */
    @PluginMethod
    public void stop(PluginCall call) {
        handler.post(() -> {
            ShiftLocationService.stop(getContext());
            call.resolve();
        });
    }

    @Override
    protected void handleOnDestroy() {
        if (ShiftLocationService.listener == listener) ShiftLocationService.listener = null;
        // Closed by the person. If Android only discards a hidden screen, sharing
        // goes on, with its notification.
        if (getActivity().isFinishing()) ShiftLocationService.stop(getContext());
        super.handleOnDestroy();
    }

    private boolean hasPreciseLocation() {
        return getContext().checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    private boolean canShowNotification() {
        Context context = getContext();
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (!manager.areNotificationsEnabled()) return false;
        NotificationChannel channel = manager.getNotificationChannel(ShiftLocationService.CHANNEL_ID);
        return channel == null || channel.getImportance() != NotificationManager.IMPORTANCE_NONE;
    }
}
