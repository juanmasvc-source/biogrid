package com.gridmakers.biogrid;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import com.gridmakers.biogrid.ReportApi.Outcome;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/** Against a tiny HTTP server on this computer. Fake tokens and FAKE coordinates. */
public class ReportApiTest {

    private static final String TOKEN = "ab".repeat(32);
    private static final String ISSUED = "200 \"" + TOKEN + "\"";
    /** Accepts the request and never answers. */
    private static final String STALL = "stall";

    private final List<String> requests = new CopyOnWriteArrayList<>();
    private final Queue<String> answers = new ArrayDeque<>();
    private final CountDownLatch stalled = new CountDownLatch(1);
    private ServerSocket server;
    private ReportApi api;

    @Before
    public void startServer() throws IOException {
        server = new ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"));
        Thread thread = new Thread(() -> {
            while (true) {
                try {
                    answer(server.accept());
                } catch (IOException closed) {
                    if (server.isClosed()) return;
                }
            }
        });
        thread.setDaemon(true);
        thread.start();
        api = new ReportApi("http://127.0.0.1:" + server.getLocalPort() + "/", "anon-key", "access-token");
    }

    @After
    public void stopServer() throws IOException {
        server.close();
    }

    private void answer(Socket socket) throws IOException {
        InputStream in = socket.getInputStream();
        ByteArrayOutputStream head = new ByteArrayOutputStream();
        while (!head.toString("UTF-8").endsWith("\r\n\r\n")) {
            int next = in.read();
            if (next == -1) throw new IOException();
            head.write(next);
        }
        String text = head.toString("UTF-8");
        int length = 0;
        for (String line : text.split("\r\n")) {
            if (line.toLowerCase().startsWith("content-length:")) length = Integer.parseInt(line.substring(15).trim());
        }
        byte[] body = new byte[length];
        for (int read = 0; read < length; ) read += in.read(body, read, length - read);
        requests.add(text + new String(body, StandardCharsets.UTF_8));

        String next = answers.remove();
        if (next.equals(STALL)) {
            stalled.countDown();
            return;
        }
        String content = next.substring(4);
        String extra = next.startsWith("302") ? "Location: /elsewhere\r\n" : "";
        socket.getOutputStream().write((
            "HTTP/1.1 " + next.substring(0, 3) + " X\r\n" + extra + "Connection: close\r\nContent-Length: " + content.length() + "\r\n\r\n" + content
        ).getBytes(StandardCharsets.UTF_8));
        socket.close();
    }

    private void expect(Outcome outcome, String code, ReportApi.Result result) {
        assertEquals(outcome, result.outcome);
        assertEquals(code, result.code);
    }

    @Test
    public void asksForATokenOnceAndReportsWithIt() {
        answers.add(ISSUED);
        answers.add("200 \"ok\"");
        answers.add("200 \"too_soon\"");
        expect(Outcome.SENT, null, api.report(0.0001, -0.002));
        expect(Outcome.SENT, null, api.report(null, null));

        assertEquals(3, requests.size());
        assertTrue(requests.get(0).startsWith("POST /rest/v1/rpc/issue_report_token "));
        assertTrue(requests.get(0).contains("Authorization: Bearer access-token"));
        assertTrue(requests.get(1).startsWith("POST /rest/v1/rpc/report_location "));
        assertTrue(requests.get(1).endsWith("{\"p_token\":\"" + TOKEN + "\",\"p_lat\":1.0E-4,\"p_lng\":-0.002}"));
        assertTrue(requests.get(2).endsWith("\"p_lat\":null,\"p_lng\":null}"));
        // As anon: the login session is never used to report.
        assertTrue(requests.get(1).contains("Authorization: Bearer anon-key"));
        assertFalse(requests.get(1).contains("access-token"));
    }

    @Test
    public void endsWithoutAnActiveShift() {
        answers.add("200 null");
        expect(Outcome.ENDED, null, api.report(0.0, 0.0));
        assertEquals(1, requests.size());
    }

    @Test
    public void endsWhenTheSessionIsNoLongerValid() {
        answers.add("401 {\"code\":\"PGRST301\",\"message\":\"JWT expired\"}");
        expect(Outcome.ENDED, null, api.report(0.0, 0.0));
    }

    @Test
    public void endsWhenTheServerSaysSo() {
        answers.add(ISSUED);
        answers.add("200 \"ended\"");
        expect(Outcome.ENDED, null, api.report(0.0, 0.0));
    }

    @Test
    public void keepsTryingAfterAFailure() {
        answers.add("404 {\"code\":\"PGRST202\",\"message\":\"secret\"}");
        answers.add(ISSUED);
        answers.add("503 upstream secret");
        answers.add("200 \"ok\"");
        expect(Outcome.FAILED, "HTTP 404 PGRST202", api.report(0.0, 0.0));
        expect(Outcome.FAILED, "HTTP 503", api.report(0.0, 0.0));
        expect(Outcome.SENT, null, api.report(0.0, 0.0));
        assertEquals(4, requests.size());
    }

    @Test
    public void neverFollowsARedirect() {
        answers.add(ISSUED);
        answers.add("302 ");
        expect(Outcome.FAILED, "HTTP 302", api.report(0.0, 0.0));
        assertEquals(2, requests.size());
    }

    @Test
    public void saysWhenThereIsNoConnection() throws IOException {
        // A port that nobody listens on any more.
        ServerSocket unused = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"));
        unused.close();
        ReportApi offline = new ReportApi("http://127.0.0.1:" + unused.getLocalPort(), "anon-key", "access-token");
        expect(Outcome.FAILED, "SIN_RED", offline.report(0.0, 0.0));
    }

    @Test(timeout = 8_000)
    public void aStalledRequestCanBeGivenUpAndTheNextOneWorks() throws InterruptedException {
        answers.add(STALL);
        answers.add(ISSUED);
        answers.add("200 \"ok\"");
        ReportApi.Result[] first = new ReportApi.Result[1];
        Thread thread = new Thread(() -> first[0] = api.report(0.0, 0.0));
        thread.start();
        assertTrue(stalled.await(5, TimeUnit.SECONDS));
        api.abort().run();
        expect(Outcome.SENT, null, api.report(0.0, 0.0));
        thread.join(5_000);
        assertEquals(Outcome.FAILED, first[0].outcome);
    }

    @Test
    public void sendsNothingOnceClosed() {
        answers.add(ISSUED);
        answers.add("200 \"ok\"");
        expect(Outcome.SENT, null, api.report(0.0, 0.0));
        api.close().run();
        expect(Outcome.FAILED, "DETENIDO", api.report(0.0, 0.0));
        assertEquals(2, requests.size());
    }

    @Test
    public void diagnosticsCountOnlyWhileHiddenAndSinceTheLastReset() {
        ShiftDiagnostics counted = new ShiftDiagnostics();
        counted.tick();
        assertEquals(0, counted.sendStarted());
        counted.setHidden(true);
        counted.tick();
        int before = counted.sendStarted();
        counted.sendFinished(before, 40, null);
        int failing = counted.sendStarted();
        counted.sendFinished(failing, 90, "SIN_RED");
        assertEquals(1, counted.ticks.count);
        assertEquals(2, counted.started.count);
        assertEquals(1, counted.succeeded.count);
        assertEquals(Integer.valueOf(1), counted.sendCodes.get("SIN_RED"));
        assertEquals(90, counted.slowestMs);

        int stale = counted.sendStarted();
        counted.reset();
        counted.sendFinished(stale, 10, null);
        assertEquals(0, counted.succeeded.count);
        assertNull(counted.sendCodes.get("SIN_RED"));
    }
}
