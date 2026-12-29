package com.gridmakers.biogrid;

import java.util.HashMap;
import java.util.Map;

/**
 * TEMPORARY (ADR-0007): what the location service did while the app was hidden.
 * Counts, times and reason codes only: never a position or a token. Used only on
 * the main thread.
 */
final class ShiftDiagnostics {

    static final class Counter {

        int count;
        /** Epoch ms, 0 if never. */
        long lastAt;

        private void add() {
            count++;
            lastAt = System.currentTimeMillis();
        }
    }

    static final ShiftDiagnostics INSTANCE = new ShiftDiagnostics();

    private boolean hidden;
    private long hiddenSince;
    private long hiddenMs;
    long shownAt;
    long since;
    /** Changes on reset, so that an upload from before is not counted. */
    private int run;

    Counter ticks;
    Counter fixes;
    Counter noFix;
    Counter started;
    Counter succeeded;
    Counter failed;
    Counter skipped;
    Map<String, Integer> fixReasons;
    Map<String, Integer> sendCodes;
    long slowestMs;

    ShiftDiagnostics() {
        reset();
    }

    void reset() {
        run++;
        since = System.currentTimeMillis();
        hiddenSince = since;
        hiddenMs = 0;
        shownAt = 0;
        ticks = new Counter();
        fixes = new Counter();
        noFix = new Counter();
        started = new Counter();
        succeeded = new Counter();
        failed = new Counter();
        skipped = new Counter();
        fixReasons = new HashMap<>();
        sendCodes = new HashMap<>();
        slowestMs = 0;
    }

    void setHidden(boolean next) {
        if (hidden == next) return;
        long now = System.currentTimeMillis();
        if (next) hiddenSince = now;
        else {
            hiddenMs += now - hiddenSince;
            shownAt = now;
        }
        hidden = next;
    }

    long hiddenMs() {
        return hiddenMs + (hidden ? System.currentTimeMillis() - hiddenSince : 0);
    }

    void tick() {
        if (hidden) ticks.add();
    }

    void fix() {
        if (hidden) fixes.add();
    }

    void noFix(String reason) {
        if (!hidden) return;
        noFix.add();
        fixReasons.merge(reason, 1, Integer::sum);
    }

    void skipped() {
        if (hidden) skipped.add();
    }

    /** Pass the result to {@link #sendFinished}; 0 when it does not count. */
    int sendStarted() {
        if (!hidden) return 0;
        started.add();
        return run;
    }

    /** {@code code} is null when it was sent. */
    void sendFinished(int startedRun, long tookMs, String code) {
        if (startedRun != run) return;
        slowestMs = Math.max(slowestMs, tookMs);
        if (code == null) {
            succeeded.add();
        } else {
            failed.add();
            sendCodes.merge(code, 1, Integer::sum);
        }
    }
}
