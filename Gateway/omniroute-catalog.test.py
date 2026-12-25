import json, pathlib, re, subprocess, tempfile, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
src = (pathlib.Path(__file__).resolve().parents[1] / "Sources/Network/OpenCodeClient.swift").read_text()
script = src.split('func verifyOmniRouteCatalog',1)[1].split('let script = #"""',1)[1].split('"""#',1)[0]
class Router(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer mock-key":
            self.send_response(401);self.end_headers();return
        ids = ["auto", "auto/fast", "auto/coding:free"]
        if self.server.fill: ids.append("opened-free-fill")
        self.send_response(200);self.end_headers()
        self.wfile.write(json.dumps({"data":[{"id": i} for i in ids]}).encode())
    def log_message(self, *args): pass
server = HTTPServer(("127.0.0.1", 0), Router)
server.fill = False
threading.Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}/v1"
try:
    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "opencode.json"
        def config(key):
            path.write_text(json.dumps({"providers":{"opened-omniroute":{"settings":{"baseURL":url,"apiKey":key}}}}))
        def check(fill, expect):
            r = subprocess.run(["node","-e",script,str(path),url,fill], text=True, capture_output=True, timeout=20)
            assert (r.returncode==0)==expect,(r.returncode,r.stdout,r.stderr)
            assert "mock-key" not in r.stdout+r.stderr
        config("mock-key")
        check("no", True)
        check("yes", False)
        server.fill=True
        check("yes", True)
        config("wrong-key")
        check("no", False)
finally:
    server.shutdown()
print("OmniRoute catalog: authenticated mock, absent combo rejected, invalid key rejected, no key in output")
