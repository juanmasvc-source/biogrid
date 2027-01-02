package com.gridmakers.biogrid;

import androidx.annotation.NonNull;
import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

/**
 * Receives the offers from Firebase, also with the app closed and without any web
 * code (ADR-0008). Never log a message or an installation ID.
 */
public class OfferMessagingService extends FirebaseMessagingService {

    interface Listener {
        void onRegistered(String installationId);
    }

    /** Null while the web code is not running: it registers again when it opens. */
    static volatile Listener listener;

    @Override
    public void onMessageReceived(@NonNull RemoteMessage received) {
        OfferMessage message = OfferMessage.read(
            received.getData(),
            received.getSentTime(),
            System.currentTimeMillis()
        );
        if (message == null) return;
        if (message.openForMs > 0) OfferNotifications.show(this, message.offerId, message.openForMs);
        else OfferNotifications.close(this, message.offerId);
    }

    @Override
    public void onRegistered(@NonNull String installationId) {
        Listener current = listener;
        if (current != null) current.onRegistered(installationId);
    }
}
