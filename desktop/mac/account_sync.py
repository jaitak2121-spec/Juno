"""Jeevan's single-account sync host. Runs on the Mac's private network."""
import argparse
import hashlib
import hmac
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import socket
import ssl
import subprocess
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

LIMIT = 2 * 1024 * 1024
COLLECTIONS = ("opportunities", "goals", "sessions", "targets", "focus")
EMPTY = {"format": "opportunity-desk", "version": 1}
DESKTOP_APPS = {
    "calculator": ("Calculator", "com.apple.calculator"),
    "calendar": ("Calendar", "com.apple.iCal"),
    "notes": ("Notes", "com.apple.Notes"),
    "reminders": ("Reminders", "com.apple.reminders"),
}


def read(path, default):
    if not path.exists():
        return default
    with path.open("rb") as source:
        data = source.read(LIMIT + 1)
    if len(data) > LIMIT:
        raise ValueError("Planner data exceeds the limit.")
    return json.loads(data)


def write(path, value):
    data = json.dumps(value, ensure_ascii=False).encode()
    if len(data) > LIMIT:
        raise ValueError("Planner data exceeds the limit.")
    temporary = path.with_suffix(".pending")
    temporary.write_bytes(data)
    temporary.replace(path)


def phone_plan(data):
    if not isinstance(data, dict) or data.get("format") != EMPTY["format"] or data.get("version") != 1:
        raise ValueError("Invalid planner data.")
    lists = data.get("workLists", {})
    if not isinstance(lists, dict) or not isinstance(lists.get("android", ""), str) or len(lists.get("android", "")) > 20_000:
        raise ValueError("Invalid work list.")
    result = {**EMPTY, "workLists": {"android": lists.get("android", "")}}
    checklists = data.get("checklists")
    if isinstance(checklists, dict) and all(isinstance(value, list) and all(isinstance(label, str) for label in value) for value in checklists.values()):
        result["checklists"] = checklists
    for key in COLLECTIONS:
        rows = data.get(key, [])
        if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
            raise ValueError("Invalid planner items.")
        result[key] = [row for row in rows if key != "sessions" or row.get("type") != "Mac focus"]
    return result


def combined(phone, mac):
    entries = {row["id"]: row for row in phone.get("sessions", []) if isinstance(row.get("id"), str)}
    entries.update({row["id"]: row for row in mac.get("sessions", []) if isinstance(row.get("id"), str)})
    lists = {**phone.get("workLists", {}), "mac": mac.get("workLists", {}).get("mac", "")}
    return {**phone, "sessions": list(entries.values()), "workLists": lists}


def plan_report(root, planner):
    snapshot = combined(read(root / "android.json", EMPTY), read(root / "mac.json", EMPTY))
    report = subprocess.run([planner, "--private-plan-brief"], input=json.dumps(snapshot).encode(),
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=4)
    return report.stdout.decode().strip()


def queue_plan_report(root, request):
    if not isinstance(request, dict) or not isinstance(request.get("id"), str):
        raise ValueError("Invalid job identifier.")
    ident = str(uuid.UUID(request["id"]))
    due = request["due"]
    if type(due) is not int or due > int(time.time() * 1000) + 366 * 86400 * 1000 or due < 0:
        raise ValueError("Invalid job time.")
    kind = request.get("kind", "plan")
    job = {"id": ident, "due": due}
    if kind == "open-app":
        app = request.get("app")
        if not isinstance(app, str) or app not in DESKTOP_APPS:
            raise ValueError("Unsupported Mac app.")
        job.update(kind=kind, app=app, title=f"Open {DESKTOP_APPS[app][0]}")
    elif kind != "plan":
        raise ValueError("Unsupported Mac job.")
    path = root / "phone-jobs.json"
    jobs = read(path, [])
    if any(job["id"] == ident for job in jobs):
        return
    if sum("result" not in job for job in jobs) >= 20:
        raise ValueError("Too many pending Mac jobs.")
    queued = [job for job in jobs if "result" not in job]
    finished = [job for job in jobs if "result" in job][-19:]
    write(path, finished + queued + [job])


def run_due_plan_report(root, planner):
    if not planner:
        return
    path = root / "phone-jobs.json"
    jobs = read(path, [])
    due = [job for job in jobs if "result" not in job and job["due"] <= int(time.time() * 1000)]
    if not due:
        return
    job = min(due, key=lambda item: item["due"])
    if job.get("kind") == "open-app":
        name, bundle = DESKTOP_APPS[job["app"]]
        try:
            subprocess.run(["/usr/bin/open", "-b", bundle], check=True, timeout=5, capture_output=True)
            job["result"] = f"macOS accepted the request to open {name}."
        except (OSError, subprocess.SubprocessError):
            job["result"] = f"The Mac couldn’t open {name}."
    else:
        try:
            job["result"] = plan_report(root, planner)
        except (OSError, ValueError, subprocess.SubprocessError):
            job["result"] = "The Mac couldn’t prepare this brief. Try scheduling it again."
    write(path, jobs)


def wake_address(host, interfaces):
    for block in re.split(r"(?m)(?=^[^\s:]+: flags=)", interfaces):
        if not re.match(r"^en\d+: flags=", block):
            continue
        if not re.search(r"(?m)^\s+inet " + re.escape(host) + r"(?:\s|$)", block):
            continue
        hardware = re.search(r"(?mi)^\s+ether ([a-f0-9]{2}(?::[a-f0-9]{2}){5})(?:\s|$)", block)
        if hardware:
            return hardware[1].replace(":", "").lower()
    return None


def tailscale_ip():
    output = subprocess.check_output(
        ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "ip", "-4"],
        text=True, timeout=4, env={**os.environ, "TAILSCALE_BE_CLI": "1"}).strip()
    if ipaddress.IPv4Address(output) not in ipaddress.IPv4Network("100.64.0.0/10"):
        raise ValueError("No Tailscale IPv4 address.")
    return output


def power_status():
    try:
        info = subprocess.check_output(["/usr/bin/pmset", "-g", "batt"], text=True, timeout=2)
        percent = re.search(r"(\d+)%", info)
        return {"power": "Plugged in" if "AC Power" in info else "On battery",
                "battery": int(percent[1]) if percent else None}
    except (OSError, subprocess.SubprocessError):
        return {}


def handler(root, secret, planner=None, wake_mac=None, away=False):
    class SyncHandler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup()
            self.connection.settimeout(5)

        def log_message(self, *args):
            pass

        def reply(self, status, value):
            data = json.dumps(value, ensure_ascii=False).encode()
            if len(data) > LIMIT * 2:
                return self.send_error(413)
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def allowed(self, *paths):
            if self.path not in paths:
                self.send_error(404)
                return False
            if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), ("Bearer " + secret).encode()):
                self.send_error(401)
                return False
            return True

        def do_GET(self):
            if not self.allowed("/sync", "/plan-brief", "/plan-jobs"):
                return
            try:
                if self.path == "/plan-jobs":
                    self.reply(200, {**EMPTY, "jobs": read(root / "phone-jobs.json", [])})
                    return
                if self.path == "/plan-brief":
                    if planner is None:
                        self.send_error(404)
                        return
                    self.reply(200, {**EMPTY, "brief": plan_report(root, planner)})
                    return
                snapshot = combined(read(root / "android.json", EMPTY), read(root / "mac.json", EMPTY))
                snapshot["desktopJobs"] = planner is not None
                snapshot["away"] = away
                if away:
                    snapshot.update(power_status())
                if wake_mac:
                    snapshot["wakeMac"] = wake_mac
                self.reply(200, snapshot)
            except (ValueError, OSError, subprocess.SubprocessError):
                self.send_error(503)

        def do_POST(self):
            if not self.allowed("/sync", "/plan-jobs", "/navigate"):
                return
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= LIMIT:
                    self.send_error(413)
                    return
                data = json.loads(self.rfile.read(size))
                if self.path == "/navigate":
                    if not away or not planner or not isinstance(data, dict):
                        self.send_error(403)
                        return
                    action, sent = data.get("action"), data.get("sent")
                    if action not in ("scroll up", "scroll down", "next tab", "previous tab") or type(sent) is not int or abs(time.time() * 1000 - sent) > 12000:
                        self.send_error(400)
                        return
                    try:
                        command = subprocess.run([planner, "--away-navigation", action, str(sent)], timeout=4)
                        self.reply(200, {**EMPTY, "sent": command.returncode == 0})
                    except subprocess.TimeoutExpired:
                        self.send_error(504)
                    return
                if self.path == "/plan-jobs":
                    if not planner:
                        self.send_error(503)
                        return
                    queue_plan_report(root, data)
                    self.reply(200, {**EMPTY, "queued": True, "kind": data.get("kind", "plan")})
                    return
                plan = phone_plan(data)
                mac = read(root / "mac.json", EMPTY)
                result = combined(plan, mac)
                if away:
                    result["completedJobs"] = [job["id"] for job in read(root / "phone-jobs.json", [])
                                               if "result" in job]
                if wake_mac:
                    result["wakeMac"] = wake_mac
                write(root / "android.json", plan)
                self.reply(200, result)
            except (ValueError, OSError, TypeError, KeyError):
                self.send_error(400)

    return SyncHandler


def serve(root, host, port, planner=None, away=False):
    address = ipaddress.IPv4Address(host)
    if away:
        if host != tailscale_ip():
            raise ValueError("Use the active Tailscale interface.")
    elif not any(address in ipaddress.IPv4Network(network) for network in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")):
        raise ValueError("Jeevan requires a private network address.")
    os.umask(0o077)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    key, cert = root / "tls.key", root / "tls.crt"
    if not key.exists() or not cert.exists():
        subprocess.run(["/usr/bin/openssl", "req", "-new", "-newkey", "rsa:2048", "-x509", "-sha256", "-nodes",
                        "-days", "3650", "-subj", "/CN=Jeevan Private Sync", "-keyout", str(key), "-out", str(cert)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    token_path = root / "account-token.json"
    token = read(token_path, {}).get("token") or secrets.token_urlsafe(32)
    write(token_path, {"token": token})
    mac = root / "mac.json"
    if not mac.exists():
        write(mac, EMPTY)
    fingerprint = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    parent = os.getppid()
    class PrivateServer(HTTPServer):
        def handle_error(self, request, client_address):
            # A client may abandon a connection after comparing its certificate pin.
            pass

    try:
        interfaces = subprocess.check_output(["/sbin/ifconfig", "-a"], text=True, timeout=2)
        wake_mac = wake_address(host, interfaces)
    except (OSError, subprocess.SubprocessError):
        wake_mac = None
    with PrivateServer((host, port), handler(root, token, planner, None if away else wake_mac, away)) as server:
        server.timeout = 2
        # Wrap after accept so connections without a TLS handshake cannot block the listening socket.
        accept = server.get_request

        def tls_request():
            connection, address = accept()
            connection.settimeout(5)
            try:
                return context.wrap_socket(connection, server_side=True), address
            except OSError:
                connection.close()
                raise

        server.get_request = tls_request
        actual_port = server.server_port
        write(root / "pairing.json", {"code": f"jeevan1|{host}|{actual_port}|{fingerprint}|{token}"})
        check_route = time.monotonic() + 30
        while os.getppid() == parent:
            if away and time.monotonic() >= check_route:
                if tailscale_ip() != host:
                    return
                check_route = time.monotonic() + 30
            server.handle_request()
            try:
                run_due_plan_report(root, planner)
            except (ValueError, OSError):
                # A transient store failure must not stop plan sync or discard queued work.
                pass


def private_ip():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.connect(("192.0.2.1", 9))
        return probe.getsockname()[0]


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("root", type=Path)
    cli.add_argument("--host")
    cli.add_argument("--port", type=int, default=8874)
    cli.add_argument("--planner")
    cli.add_argument("--away", action="store_true")
    args = cli.parse_args()
    serve(args.root, tailscale_ip() if args.away else (args.host or private_ip()), args.port, args.planner, args.away)
