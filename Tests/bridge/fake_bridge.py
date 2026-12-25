"""A stand-in for a Hue Bridge with the demo home. Usage: fake_bridge.py <folder for certificate and port>"""
import json, os, queue, ssl, subprocess, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

folder = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
home = {r["id"]: r for r in json.load(open(f"{here}/../demo.json"))["data"] if "id" in r}
listeners, puts, asked = [], [], 0


def push(kind, data):
    for q in list(listeners):
        q.put([{"type": kind, "id": "e", "creationtime": "", "data": data}])


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_): pass

    def answer(self, body, code=200):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self): return json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")

    def allowed(self):
        if self.headers.get("hue-application-key") == "secret": return True
        self.answer({"errors": [{}]}, 403)

    def do_POST(self):
        global asked
        body = self.body()
        if self.path == "/test/push":  # someone else changes something
            for r in body: home[r["id"]].update(r)
            push("update", body)
            return self.answer({})
        asked += 1
        self.answer([{"success": {"username": "secret"}}] if asked > 2 else [{"error": {"type": 101, "description": "link button not pressed"}}])

    def do_GET(self):
        if self.path == "/test/puts": return self.answer(puts)
        if not self.allowed(): return
        if self.path == "/clip/v2/resource": return self.answer({"errors": [], "data": list(home.values())})
        q = queue.Queue()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        self.wfile.write(b": hi\n\n")
        listeners.append(q)
        try:
            while True:
                self.wfile.write(f"id: 1:0\ndata: {json.dumps(q.get())}\n\n".encode())
        except OSError:
            listeners.remove(q)

    def do_PUT(self):
        body = self.body()
        if not self.allowed(): return
        _, id = self.path.rsplit("/", 2)[1:]
        puts.append([id, body])
        if "recall" not in body: home[id].update(body)
        self.answer({"errors": [], "data": []})
        push("update", [{"id": id, "type": home[id]["type"], **{k: v for k, v in body.items() if k != "recall"}}])


subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes", "-days", "30",
                "-subj", "/C=NL/O=Philips Hue/CN=C42996FFFE000001", "-keyout", f"{folder}/key.pem", "-out", f"{folder}/cert.pem"],
               check=True, capture_output=True)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(f"{folder}/cert.pem", f"{folder}/key.pem")
server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
server.daemon_threads = True
server.socket = context.wrap_socket(server.socket, server_side=True)
with open(f"{folder}/port.tmp", "w") as f: f.write(str(server.server_port))
os.rename(f"{folder}/port.tmp", f"{folder}/port")
threading.Timer(60, lambda: os._exit(0)).start()
server.serve_forever()
