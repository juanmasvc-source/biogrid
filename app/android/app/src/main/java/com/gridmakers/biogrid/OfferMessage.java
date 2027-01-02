package com.gridmakers.biogrid;

import java.util.Map;
import java.util.regex.Pattern;

/**
 * What the Edge Function offer-push says about one offer (ADR-0008), without
 * anything from Android so that it can be tested on a computer.
 */
final class OfferMessage {

    /** The longest that an offer lasts (offer_window() in migration 0016). */
    private static final long MAX_OPEN_MS = 60_000;
    private static final Pattern OFFER_ID = Pattern.compile("[0-9a-f-]{36}");

    final String offerId;
    /** How long to keep the notification; 0 means that the offer is over. */
    final long openForMs;

    private OfferMessage(String offerId, long openForMs) {
        this.offerId = offerId;
        this.openForMs = openForMs;
    }

    /**
     * Null when it is not a message of ours.
     *
     * @param sentAt when Firebase got it, by Firebase's clock
     * @param now    when the phone got it, by the phone's clock
     */
    static OfferMessage read(Map<String, String> data, long sentAt, long now) {
        String offerId = data.get("offer_id");
        if (offerId == null || !OFFER_ID.matcher(offerId).matches()) return null;
        if ("offer_closed".equals(data.get("event"))) return new OfferMessage(offerId, 0);
        if (!"offer_open".equals(data.get("event"))) return null;

        long left;
        try {
            left = Math.min(Long.parseLong(data.get("seconds_left")) * 1_000, MAX_OPEN_MS);
        } catch (NumberFormatException exception) {
            return null;
        }
        if (left <= 0) return null;
        // Firebase drops it at the deadline, so a longer delay than that, or one
        // below zero, only means that the phone's clock is wrong.
        long delay = now - sentAt;
        return new OfferMessage(offerId, delay > 0 && delay < left ? left - delay : left);
    }
}
