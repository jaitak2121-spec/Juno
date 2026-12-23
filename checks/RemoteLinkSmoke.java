package app.opportunitydesk;

import java.net.*;
import java.io.IOException;

public class RemoteLinkSmoke {
    public static void main(String[] args) throws Exception {
        int[] tries = {0};
        boolean ready = RemoteLink.check(() -> {
            if (++tries[0] == 1) throw new SocketTimeoutException();
            return true;
        });
        if (!ready || tries[0] != 2) throw new AssertionError();
        try {
            RemoteLink.check(() -> { tries[0]++; throw new IOException("Rejected"); });
            throw new AssertionError();
        } catch (IOException expected) {
            if (tries[0] != 3) throw new AssertionError();
        }
        for (String greeting : new String[]{"RFB 003.008", "HTTP", "RF"}) {
            try (var server = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))) {
                var writer = new Thread(() -> {
                    try (var socket = server.accept()) {
                        socket.getOutputStream().write(greeting.getBytes(java.nio.charset.StandardCharsets.US_ASCII));
                    } catch (IOException e) { throw new AssertionError(e); }
                });
                writer.start();
                if (RemoteLink.screenReady("127.0.0.1", server.getLocalPort()) != greeting.startsWith("RFB "))
                    throw new AssertionError(greeting);
                writer.join();
            }
        }
        if (args.length == 1 && !RemoteLink.screenReady(args[0], 5900)) throw new AssertionError();
        System.out.println("Remote link checks passed");
    }
}
