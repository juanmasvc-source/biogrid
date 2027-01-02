package com.gridmakers.biogrid;

import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.google.firebase.messaging.FirebaseMessaging;

/**
 * Lets the web code register this phone for offers, and remove the notification
 * of an offer that it knows is over (ADR-0008). Showing it needs no web code.
 */
@CapacitorPlugin(name = "OfferPush")
public class OfferPushPlugin extends Plugin {

    private final OfferMessagingService.Listener listener = (installationId) -> {
        JSObject data = new JSObject();
        data.put("installationId", installationId);
        notifyListeners("registered", data);
    };

    @Override
    public void load() {
        OfferMessagingService.listener = listener;
    }

    /** Asks Firebase to accept this phone. The ID arrives in the "registered" event. */
    @PluginMethod
    public void register(PluginCall call) {
        OfferNotifications.createChannel(getContext());
        JSObject result = new JSObject();
        result.put("canAlert", OfferNotifications.canAlert(getContext()));
        try {
            FirebaseMessaging.getInstance()
                .register()
                .addOnCompleteListener(task -> {
                    if (task.isSuccessful()) call.resolve(result);
                    else call.reject("Firebase did not register this phone.");
                });
        } catch (RuntimeException exception) {
            // An APK compiled without google-services.json.
            call.reject("Firebase is not available.");
        }
    }

    /** For signing out. Safe to call at any time. */
    @PluginMethod
    public void unregister(PluginCall call) {
        OfferNotifications.removeAll(getContext());
        try {
            FirebaseMessaging.getInstance()
                .unregister()
                .addOnCompleteListener(task -> {
                    if (task.isSuccessful()) call.resolve();
                    else call.reject("Firebase did not unregister this phone.");
                });
        } catch (RuntimeException exception) {
            call.resolve();
        }
    }

    @PluginMethod
    public void close(PluginCall call) {
        String offerId = call.getString("offerId");
        if (offerId != null) OfferNotifications.close(getContext(), offerId);
        call.resolve();
    }

    @Override
    protected void handleOnDestroy() {
        if (OfferMessagingService.listener == listener) OfferMessagingService.listener = null;
        super.handleOnDestroy();
    }
}
