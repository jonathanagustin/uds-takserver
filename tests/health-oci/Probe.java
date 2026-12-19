// Copyright 2026 uds-takserver authors
// SPDX-License-Identifier: GPL-3.0-only

// Exercise the actual UDS TAK health endpoint with synthetic input only.
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;

public class Probe {
    static void expect(String route, int expected) throws Exception {
        HttpURLConnection connection = (HttpURLConnection)
            URI.create("http://127.0.0.1:8081/" + route).toURL().openConnection();
        connection.setConnectTimeout(5000);
        connection.setReadTimeout(5000);
        int status = connection.getResponseCode();
        connection.disconnect();
        if (status != expected) throw new AssertionError(route + " returned " + status);
        System.out.println(route + "=" + status);
    }

    public static void main(String[] args) throws Exception {
        Health.main(args);
        Path state = Files.createDirectories(Path.of("/tmp/health")).resolve("api");
        expect("healthz", 200);
        Files.writeString(state, "1 1 stale");
        expect("api", 503);
        Files.writeString(state, (System.currentTimeMillis()/1000) + " 1 fresh");
        expect("api", 200);
        System.out.println("UDS_HEALTH_PASS");
    }
}
