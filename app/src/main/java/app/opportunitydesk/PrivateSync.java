package app.opportunitydesk;

import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;
import org.json.JSONObject;

record PrivateSync(String host, int port, byte[] fingerprint, String token) {
    static final String SECRET = "privateSync";

    static PrivateSync parse(String code) {
        String[] fields = code.trim().split("\\|", -1);
        if (fields.length != 5 || !fields[0].equals("jeevan1") ||
            !fields[1].matches("[0-9]{1,3}(?:\\.[0-9]{1,3}){3}") ||
            !fields[2].matches("[0-9]{1,5}") || !fields[3].matches("[a-f0-9]{64}") ||
            !fields[4].matches("[A-Za-z0-9_-]{43}")) {
            throw new IllegalArgumentException("Invalid pairing code.");
        }
        String[] parts = fields[1].split("\\.");
        for (String part : parts) if (Integer.parseInt(part) > 255 ||
            !Integer.toString(Integer.parseInt(part)).equals(part)) throw new IllegalArgumentException("Invalid host.");
        int first = Integer.parseInt(parts[0]);
        int second = Integer.parseInt(parts[1]);
        int port = Integer.parseInt(fields[2]);
        boolean local = (first == 100 && second >= 64 && second <= 127) || first == 10 || (first == 172 && second >= 16 && second <= 31) ||
            (first == 192 && second == 168);
        if (!local || port < 1024 || port > 65535) throw new IllegalArgumentException("Use a private network.");
        byte[] digest = new byte[32];
        for (int i = 0; i < digest.length; i++) digest[i] = (byte) Integer.parseInt(fields[3].substring(i * 2, i * 2 + 2), 16);
        return new PrivateSync(fields[1], port, digest, fields[4]);
    }

    JSONObject request(JSONObject snapshot) throws Exception {
        return request("/sync", snapshot);
    }

    static boolean validWakeMac(String input) {
        return input != null && input.matches("[a-f0-9]{12}") && !input.equals("000000000000")
            && (Integer.parseInt(input.substring(0, 2), 16) & 1) == 0;
    }

    static byte[] wakePacket(String input) {
        if (!validWakeMac(input)) throw new IllegalArgumentException("Invalid Mac network address.");
        byte[] packet = new byte[102];
        java.util.Arrays.fill(packet, 0, 6, (byte) 0xff);
        for (int index = 0; index < 6; index++) {
            byte section = (byte) Integer.parseInt(input.substring(index * 2, index * 2 + 2), 16);
            for (int repeat = 0; repeat < 16; repeat++) packet[6 + repeat * 6 + index] = section;
        }
        return packet;
    }

    private static int addressNumber(byte[] bytes) {
        return java.nio.ByteBuffer.wrap(bytes).getInt();
    }

    void wake(ConnectivityManager connectivity, String mac) throws IOException {
        var target = InetAddress.getByName(host);
        var payload = wakePacket(mac);
        for (var network : connectivity.getAllNetworks()) {
            var capabilities = connectivity.getNetworkCapabilities(network);
            var link = connectivity.getLinkProperties(network);
            if (link == null || capabilities == null ||
                !(capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                    || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) continue;
            for (var local : link.getLinkAddresses()) {
                int prefix = local.getPrefixLength();
                if (!(local.getAddress() instanceof Inet4Address) || prefix < 1 || prefix > 30) continue;
                int mask = -1 << (32 - prefix);
                int range = addressNumber(local.getAddress().getAddress()) & mask;
                if ((addressNumber(target.getAddress()) & mask) != range) continue;
                byte[] address = java.nio.ByteBuffer.allocate(4).putInt(range | ~mask).array();
                try (var socket = new DatagramSocket()) {
                    socket.setBroadcast(true);
                    network.bindSocket(socket);
                    socket.send(new DatagramPacket(payload, payload.length, InetAddress.getByAddress(address), 9));
                    socket.send(new DatagramPacket(payload, payload.length, target, 9));
                    return;
                }
            }
        }
        throw new IOException("Connect to the same local network as the paired Mac.");
    }

    boolean navigate(String action, long sent) throws Exception {
        var message = new JSONObject().put("action", action).put("sent", sent);
        return request("/navigate", message).optBoolean("sent");
    }

    String planBrief() throws Exception {
        String brief = request("/plan-brief", null).optString("brief").trim();
        if (brief.isEmpty()) throw new IOException("The Mac returned an empty plan brief.");
        return brief;
    }

    void scheduleMacJob(String id, long due, String app) throws Exception {
        var job = new JSONObject();
        job.put("id", id);
        job.put("due", due);
        if (app != null) {
            job.put("kind", "open-app");
            job.put("app", app);
            if (!request("/sync", null).optBoolean("desktopJobs")) {
                throw new IOException("Update Juno on the Mac before sending app commands.");
            }
        }
        var response = request("/plan-jobs", job);
        if (!response.optBoolean("queued") || (app != null && !"open-app".equals(response.optString("kind")))) {
            throw new IOException("The Mac did not queue this job.");
        }
    }

    org.json.JSONArray planJobs() throws Exception {
        var jobs = request("/plan-jobs", null).optJSONArray("jobs");
        if (jobs == null) throw new IOException("The Mac returned no job list.");
        return jobs;
    }

    private JSONObject request(String path, JSONObject snapshot) throws Exception {
        var trust = new X509TrustManager() {
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }

            @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException {
                throw new CertificateException("Client certificates are not used.");
            }

            @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
                if (chain == null || chain.length == 0) throw new CertificateException("Missing Juno certificate.");
                chain[0].checkValidity();
                try {
                    var digest = MessageDigest.getInstance("SHA-256").digest(chain[0].getEncoded());
                    if (!MessageDigest.isEqual(digest, fingerprint)) throw new CertificateException("This is not the paired Mac.");
                } catch (java.security.NoSuchAlgorithmException error) {
                    throw new CertificateException(error);
                }
            }
        };
        var ssl = SSLContext.getInstance("TLS");
        ssl.init(null, new TrustManager[]{trust}, null);
        var address = new URL("https", host, port, path);
        var connection = (HttpsURLConnection) address.openConnection(java.net.Proxy.NO_PROXY);
        connection.setSSLSocketFactory(ssl.getSocketFactory());
        // The pairing code binds this literal private address to one exact certificate.
        connection.setHostnameVerifier((name, session) -> host.equals(name));
        connection.setInstanceFollowRedirects(false);
        connection.setConnectTimeout(host.startsWith("100.") ? 9_000 : 4_000);
        connection.setReadTimeout(8_000);
        connection.setRequestProperty("Authorization", "Bearer " + token);
        try {
            if (snapshot != null) {
                byte[] bytes = snapshot.toString().getBytes(StandardCharsets.UTF_8);
                if (bytes.length > 2 * 1024 * 1024) throw new IOException("The private plan is too large.");
                connection.setRequestMethod("POST");
                connection.setDoOutput(true);
                connection.setFixedLengthStreamingMode(bytes.length);
                connection.setRequestProperty("Content-Type", "application/json");
                try (var output = connection.getOutputStream()) { output.write(bytes); }
            }
            if (connection.getResponseCode() != 200) throw new IOException("Could not reach your Juno account.");
            try (var input = connection.getInputStream()) { return Handoff.read(input); }
        } finally {
            connection.disconnect();
        }
    }
}
