"""A pretend download site, with the things that go wrong on real ones. Used by parts.sh."""
import http.server, random, sys, threading, time
SIZE = 3_000_000; DATA = random.Random(7).randbytes(SIZE); seen = {}; log = []
class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def page(self, code, text, **more):
        self.send_response(code)
        for k, v in more.items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(text))); self.end_headers(); self.wfile.write(text)
    def do_GET(self):
        how = self.path.split("/")[1]; ask = self.headers.get("Range"); n = seen[how] = seen.get(how, 0) + 1
        if how == "log": return self.page(200, "\n".join(log).encode())
        log.append(f"{how} {ask or 'all'}")
        if how == "moved": return self.page(302, b"", Location="/plain/model.bin")
        if how == "page": return self.page(200, b"<html>Welcome to Cafe WiFi. Please sign in.</html>")
        if how == "gone": return self.page(404, b"not here")
        if how == "busy" and n <= 2: return self.page(503, b"try later")
        start = int(ask[6:].split("-")[0]) if ask and how != "norange" else 0
        if how == "wrongrange" and ask and n == 2: start = 0
        data = bytearray(DATA)
        if how == "damaged": data[1_500_000] ^= 1
        if start >= SIZE: return self.page(416, b"")
        self.send_response(206 if ask and how != "norange" else 200)
        if ask and how != "norange": self.send_header("Content-Range", f"bytes {start}-{SIZE - 1}/{SIZE}")
        self.send_header("Content-Length", str(SIZE - start)); self.end_headers()
        cut = {"cut": 350_000, "norange": 1_000_000 if n == 1 else 0, "wrongrange": 1_000_000 if n == 1 else 0, "stuck": 1_000_000 if n == 1 else 0}.get(how, 0)
        try:
            at = start
            while at < SIZE and not (cut and at - start >= cut):
                self.wfile.write(data[at:at + 50_000]); at += 50_000
                if how == "slow": time.sleep(0.03)
            self.wfile.flush()
            if how == "stuck" and n == 1: time.sleep(4)
            elif cut: time.sleep(0.15)                      # what's been sent has arrived by the time the line drops
        except (BrokenPipeError, ConnectionResetError): pass
        if cut: self.close_connection = True
class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    def handle_error(self, *a): pass
import hashlib
s = Server(("127.0.0.1", 0), Site)
print(s.server_port, SIZE, hashlib.sha256(DATA).hexdigest(), flush=True)
threading.Thread(target=lambda: (sys.stdin.read(), s.shutdown())).start()      # stops when whoever started it has gone
s.serve_forever()
