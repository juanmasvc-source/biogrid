package com.gridmakers.biogrid;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import java.util.HashMap;
import java.util.Map;
import org.junit.Test;

public class OfferMessageTest {

    private static final String OFFER = "00000000-0000-4000-8000-00000000000a";
    private static final long SENT = 1_800_000_000_000L;

    private static Map<String, String> data(String event, String offerId, String seconds) {
        Map<String, String> data = new HashMap<>();
        if (event != null) data.put("event", event);
        if (offerId != null) data.put("offer_id", offerId);
        if (seconds != null) data.put("seconds_left", seconds);
        return data;
    }

    private static long openFor(String seconds, long delay) {
        return OfferMessage.read(data("offer_open", OFFER, seconds), SENT, SENT + delay).openForMs;
    }

    @Test
    public void staysForTheTimeLeft() {
        assertEquals(57_000, openFor("57", 0));
        assertEquals(OFFER, OfferMessage.read(data("offer_open", OFFER, "57"), SENT, SENT).offerId);
    }

    @Test
    public void countsTheTimeSpentOnTheWay() {
        assertEquals(37_000, openFor("57", 20_000));
    }

    @Test
    public void ignoresAPhoneClockThatIsWrong() {
        assertEquals(57_000, openFor("57", 3_600_000));
        assertEquals(57_000, openFor("57", -3_600_000));
    }

    @Test
    public void neverStaysLongerThanAnOffer() {
        assertEquals(60_000, openFor("9999", 0));
    }

    @Test
    public void readsTheEndOfAnOffer() {
        assertEquals(0, OfferMessage.read(data("offer_closed", OFFER, "0"), SENT, SENT).openForMs);
    }

    @Test
    public void ignoresAnythingElse() {
        assertNull(OfferMessage.read(data(null, null, null), SENT, SENT));
        assertNull(OfferMessage.read(data("other", OFFER, "57"), SENT, SENT));
        assertNull(OfferMessage.read(data("offer_open", "not an id", "57"), SENT, SENT));
        assertNull(OfferMessage.read(data("offer_open", OFFER, null), SENT, SENT));
        assertNull(OfferMessage.read(data("offer_open", OFFER, "x"), SENT, SENT));
        assertNull(OfferMessage.read(data("offer_open", OFFER, "0"), SENT, SENT));
    }
}
