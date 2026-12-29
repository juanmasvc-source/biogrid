package com.gridmakers.biogrid;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The two server calls of a shift (migration 0015, ADR-0007), without anything
 * from Android so that they can be tested on a computer. Never log or show a
 * token, a position, or the text of an answer.
 */
final class ReportApi {

    enum Outcome {
        /** The server has the location, or confirmed that the shift goes on. */
        SENT,
        /** No active shift for this token or session: stop sharing. */
        ENDED,
        /** Try again at the next tick. */
        FAILED,
    }

    static final class Result {

        final Outcome outcome;
        /** Why it failed: a short code, never the server's text. */
        final String code;

        private Result(Outcome outcome, String code) {
            this.outcome = outcome;
            this.code = code;
        }
    }

    private static final int TIMEOUT_MS = 10_000;
    private static final int MAX_ANSWER_BYTES = 4_096;
    private static final Pattern TOKEN = Pattern.compile("\"([0-9a-f]{64})\"");
    private static final Pattern ERROR_CODE = Pattern.compile("\"code\"\\s*:\\s*\"([A-Za-z0-9]{1,10})\"");

    private final String baseUrl;
    private final String anonKey;
    /** Only for asking for the report token; forgotten once there is one. */
    private volatile String accessToken;
    private volatile String reportToken;
    /** Changes when a call is given up, so that its late answer is ignored. */
    private volatile int attempt;
    private volatile HttpURLConnection connection;

    ReportApi(String baseUrl, String anonKey, String accessToken) {
        this.baseUrl = baseUrl.replaceAll("/+$", "");
        this.anonKey = anonKey;
        this.accessToken = accessToken;
    }

    /**
     * Sends a position, or with nulls only asks whether the shift goes on. Asks
     * for the report token first when there is none. One call at a time.
     */
    Result report(Double latitude, Double longitude) {
        int mine = attempt;
        try {
            String token = reportToken;
            if (token == null) {
                String access = accessToken;
                if (access == null) return new Result(Outcome.FAILED, "DETENIDO");
                Answer answer = post(mine, "issue_report_token", access, "{}");
                // The session expired or was revoked. Only the web code can renew it.
                if (answer.status == 401 || answer.status == 403) return new Result(Outcome.ENDED, null);
                if (answer.status != 200) return failed(answer);
                Matcher issued = TOKEN.matcher(answer.body.trim());
                // null: this session has no active shift.
                if (!issued.matches()) return new Result(Outcome.ENDED, null);
                token = issued.group(1);
                if (!keepToken(mine, token)) throw new IOException();
            }
            String body =
                "{\"p_token\":\"" + token + "\",\"p_lat\":" + latitude + ",\"p_lng\":" + longitude + "}";
            Answer answer = post(mine, "report_location", anonKey, body);
            if (answer.status != 200) return failed(answer);
            switch (answer.body.trim()) {
                case "\"ok\"":
                case "\"too_soon\"":
                    return new Result(Outcome.SENT, null);
                case "\"ended\"":
                    return new Result(Outcome.ENDED, null);
                case "\"invalid\"":
                    return new Result(Outcome.FAILED, "invalid");
                default:
                    return new Result(Outcome.FAILED, "RESPUESTA");
            }
        } catch (SocketTimeoutException exception) {
            return new Result(Outcome.FAILED, "TIEMPO_AGOTADO");
        } catch (IOException exception) {
            return new Result(Outcome.FAILED, "SIN_RED");
        } catch (RuntimeException exception) {
            return new Result(Outcome.FAILED, exception.getClass().getSimpleName());
        }
    }

    /** False when the call was given up meanwhile: a later one has its own token. */
    private synchronized boolean keepToken(int mine, String token) {
        if (mine != attempt) return false;
        reportToken = token;
        accessToken = null;
        return true;
    }

    /**
     * Gives up the call in progress at once. Run what it returns outside the main
     * thread: it closes the connection.
     */
    synchronized Runnable abort() {
        attempt++;
        HttpURLConnection open = connection;
        return () -> {
            if (open != null) open.disconnect();
        };
    }

    /** As {@link #abort()}, and forgets the tokens. Not usable afterwards. */
    synchronized Runnable close() {
        accessToken = null;
        reportToken = null;
        return abort();
    }

    private static Result failed(Answer answer) {
        Matcher code = ERROR_CODE.matcher(answer.body);
        return new Result(Outcome.FAILED, "HTTP " + answer.status + (code.find() ? " " + code.group(1) : ""));
    }

    private static final class Answer {

        final int status;
        final String body;

        Answer(int status, String body) {
            this.status = status;
            this.body = body;
        }
    }

    private Answer post(int mine, String function, String bearer, String body) throws IOException {
        HttpURLConnection open = (HttpURLConnection) new URL(baseUrl + "/rest/v1/rpc/" + function).openConnection();
        connection = open;
        try {
            if (mine != attempt) throw new IOException();
            open.setRequestMethod("POST");
            open.setConnectTimeout(TIMEOUT_MS);
            open.setReadTimeout(TIMEOUT_MS);
            open.setUseCaches(false);
            // A token must never follow a redirect to another address.
            open.setInstanceFollowRedirects(false);
            open.setDoOutput(true);
            open.setRequestProperty("apikey", anonKey);
            open.setRequestProperty("Authorization", "Bearer " + bearer);
            open.setRequestProperty("Content-Type", "application/json");
            open.setRequestProperty("Accept", "application/json");
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            open.setFixedLengthStreamingMode(bytes.length);
            try (OutputStream out = open.getOutputStream()) {
                out.write(bytes);
            }
            int status = open.getResponseCode();
            return new Answer(status, read(status < 400 ? open.getInputStream() : open.getErrorStream()));
        } finally {
            if (connection == open) connection = null;
            open.disconnect();
        }
    }

    private static String read(InputStream stream) throws IOException {
        if (stream == null) return "";
        try (InputStream in = stream) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[1_024];
            int count;
            while (bytes.size() < MAX_ANSWER_BYTES && (count = in.read(buffer)) != -1) {
                bytes.write(buffer, 0, count);
            }
            return new String(bytes.toByteArray(), StandardCharsets.UTF_8);
        }
    }
}
