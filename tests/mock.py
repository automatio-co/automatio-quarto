"""Stand-in for the Automatio API: python3 mock.py <port> <log file>. Keys: test-key works, poor-key has no credits, all others are refused."""
import json, struct, sys, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

polls, jobs = {}, {}

def png():
    raw = b"".join(b"\0" + b"\x30\x80\xc0" * 320 for _ in range(200))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 320, 200, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

class Api(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def reply(self, status, value, kind="application/json"):
        data = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "authorization, content-type")
        self.end_headers()
        self.wfile.write(data)
    def do_OPTIONS(self):
        self.reply(204, b"")
    def do_GET(self):
        self.handle_call(None)
    def do_POST(self):
        self.handle_call(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
    def handle_call(self, body):
        with open(sys.argv[2], "a", encoding="utf-8") as log:
            log.write(json.dumps([self.command, self.path, body]) + "\n")
        if self.path == "/shot.png":
            return self.reply(200, png(), "image/png")
        key = (self.headers["Authorization"] or "").removeprefix("Bearer ")
        if key == "poor-key" and self.path != "/api/v1/me":
            return self.reply(402, {"success": False, "error": "No credits left.", "remedy": {"action": "Add credits at https://automatio.ai/pricing."}})
        if key not in ("test-key", "poor-key"):
            return self.reply(401, {"success": False, "error": "This API key is not valid."})
        route = self.path.removeprefix("/api/v1")
        if route == "/me":
            return self.reply(200, {"success": True, "name": "Test key"})
        if route == "/tools/web_search":
            return self.reply(200, {"success": True, "data": {"results": [{"title": f"Result {n} for {body['query']}", "url": f"https://example.com/{n}", "description": f"Text {n} with \"quotes\" and ünï"} for n in range(1, 9)]}})
        if route == "/tools/web_read_url":
            return self.reply(200, {"success": True, "data": {"url": body["url"], "title": "Example", "content": "# Example\n\nText of the page.", "length": 28}})
        if route == "/tools/web_screenshot":
            return self.reply(200, {"success": True, "data": {"screenshotUrl": f"http://{self.headers['Host']}/shot.png"}})
        if route == "/agent":
            job = "job-" + body["idempotencyKey"][-12:]
            jobs[job] = body["goal"]
            return self.reply(202, {"success": True, "jobId": job})
        job = route.removeprefix("/agent/")
        if job in jobs:
            polls[job] = polls.get(job, 0) + 1
            goal = jobs[job]
            if "still working" in goal or polls[job] < 2:
                return self.reply(200, {"success": True, "jobId": job, "status": "running"})
            if "please fail" in goal:
                return self.reply(200, {"success": True, "jobId": job, "status": "failed", "error": "The model stopped."})
            if "please ask" in goal:
                return self.reply(200, {"success": True, "jobId": job, "status": "awaiting_input"})
            return self.reply(200, {"success": True, "jobId": job, "status": "completed", "result": "I have the facts. Here is the text:\n\n=== TEXT ===\n\n## Short answer\n\nParis is the capital of **France**.\n\n<script>alert(1)</script>\n\n- Source: [Example](https://example.com)"})
        self.reply(404, {"success": False, "error": "Not found."})
    def log_message(self, *_):
        pass

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Api).serve_forever()
