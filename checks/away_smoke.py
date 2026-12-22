"""Run with a built DeskAssistant executable and Tailscale connected. Uses a disposable account."""
import hashlib
import http.client
import json
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import time
import uuid

script = Path(__file__).resolve().parents[1] / "desktop/mac/account_sync.py"
with tempfile.TemporaryDirectory() as tmp:
    pairing = Path(tmp) / "pairing.json"
    server = subprocess.Popen([sys.executable, str(script), tmp, "--away", "--port", "0",
                               "--planner", sys.argv[1]])
    try:
        for _ in range(100):
            if pairing.exists() or server.poll() is not None:
                break
            time.sleep(.1)
        _, host, port, pin, token = json.loads(pairing.read_text())["code"].split("|")

        def request(path, data=None, auth=True, expected=200):
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname = False
            context.verify_mode = ssl.CERT_NONE
            conn = http.client.HTTPSConnection(host, int(port), context=context, timeout=6)
            try:
                conn.connect()
                assert hashlib.sha256(conn.sock.getpeercert(True)).hexdigest() == pin
                conn.request("POST" if data else "GET", path, json.dumps(data) if data else None,
                             {"Authorization": "Bearer " + token} if auth else {})
                result = conn.getresponse()
                if not auth:
                    assert result.status == 401
                    return
                assert result.status == expected, result.status
                if expected != 200:
                    return
                return json.loads(result.read())
            finally:
                conn.close()

        request("/sync", auth=False)
        request("/navigate", {"action": "scroll up", "sent": 0}, expected=400)
        request("/navigate", {"action": "invalid", "sent": int(time.time() * 1000)}, expected=400)
        request("/navigate", {"action": "next tab", "sent": 0}, auth=False)
        status = request("/sync")
        assert status["away"] and status["desktopJobs"] and "wakeMac" not in status
        assert request("/sync", {"format": "opportunity-desk", "version": 1,
                                 "workLists": {"android": "Sample"}})["workLists"]["android"] == "Sample"
        job = {"id": str(uuid.uuid4()), "due": 0}
        for _ in range(2):
            assert request("/plan-jobs", job)["queued"]
        jobs = request("/plan-jobs")["jobs"]
        assert len(jobs) == 1 and jobs[0]["result"] == request("/plan-brief")["brief"]
        refreshed = request("/sync", {"format": "opportunity-desk", "version": 1})
        assert refreshed["completedJobs"] == [job["id"]]
        print("Tailscale HTTPS, certificate pin, authentication, sync, planner and deduplication passed")
    finally:
        server.terminate()
        server.wait()
