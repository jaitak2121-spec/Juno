package app.opportunitydesk;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketException;
import java.net.SocketTimeoutException;

final class RemoteLink {
    // Give a new cellular/VPN route time to come up. Never replay jobs or navigation.
    interface Probe<T> { T run() throws Exception; }

    static <T> T check(Probe<T> readOnly) throws Exception {
        try {
            return readOnly.run();
        } catch (SocketTimeoutException | SocketException transientFailure) {
            Thread.sleep(850);
            return readOnly.run();
        }
    }

    static boolean screenReady(String host, int port) throws IOException {
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(host, port), 5500);
            socket.setSoTimeout(3500);
            var input = socket.getInputStream();
            // Only read the VNC greeting. No credentials, input or screen content.
            for (char expected : "RFB ".toCharArray()) {
                if (input.read() != expected) return false;
            }
            return true;
        }
    }
}
