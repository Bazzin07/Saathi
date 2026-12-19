"""Serve Saathi and its provider integrations on the local loopback interface."""
import argparse
from functools import partial
import json
import os
from pathlib import Path
from http.server import BaseHTTPRequestHandler, SimpleHTTPRequestHandler, ThreadingHTTPServer
from .current_weather import CurrentWeather


class Local(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path == "/v1/voice/reply":
            return self.voice_reply()
        return self.send_error(404)

    def do_GET(self):
        if self.path == "/health":
            data = b'{"ok":true}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if self.path == "/v1/weather/current":
            return self.current_weather()
        return self.send_error(404)

    def current_weather(self):
        host = self.headers.get("Host")
        hosts = {f"{name}:{self.server.server_port}" for name in ("127.0.0.1", "localhost")}
        if (host not in hosts or self.headers.get("Origin") not in (None, f"http://{host}")
                or self.headers.get("X-Saathi-Weather") != "current-v1"):
            return self.send_error(403)
        weather = getattr(self.server, "current_weather", None)
        result = weather.get() if weather else None
        data = json.dumps(result if result else {"error": "unavailable"}).encode()
        self.send_response(200 if result else 503)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def voice_reply(self):
        host = self.headers.get("Host")
        origin = self.headers.get("Origin")
        hosts = {f"{name}:{self.server.server_port}" for name in ("127.0.0.1", "localhost")}
        if (self.command != "POST" or host not in hosts or
                origin not in (None, f"http://{host}") or
                self.headers.get("X-Saathi-Voice") != "reply-v1"):
            self.send_error(403)
            return
        replies = getattr(self.server, "voice_replies", None)
        if replies is None:
            self.send_error(503, "Hosted replies are disabled")
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if (not 0 < size <= 192 or "Transfer-Encoding" in self.headers or
                    self.headers.get("Content-Type") != "application/json"):
                raise ValueError
            self.connection.settimeout(3)
            body = self.rfile.read(size)
            if len(body) != size:
                raise ValueError
            payload = json.loads(body)
        except (ValueError, OSError, RecursionError):
            self.send_error(400)
            return
        status, audio = replies.synthesize(payload)
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        if status == 200:
            self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(audio)))
        self.end_headers()
        if audio:
            try:
                self.wfile.write(audio)
            except (BrokenPipeError, ConnectionResetError):
                pass


class Preview(Local, SimpleHTTPRequestHandler):
    """Serve the built Flutter preview and provider routes from one loopback origin."""

    def allowed(self):
        hosts = {f"127.0.0.1:{self.server.server_port}", f"localhost:{self.server.server_port}"}
        host = self.headers.get("Host")
        return host in hosts and self.headers.get("Origin") in (None, f"http://{host}")

    def do_GET(self):
        if self.path.partition("?")[0] == "/health" or self.path == "/v1/weather/current":
            return Local.do_GET(self)
        return SimpleHTTPRequestHandler.do_GET(self)

    def send_head(self):
        if not self.allowed():
            self.send_error(403)
            return None
        target = Path(self.translate_path(self.path)).resolve()
        root = Path(self.directory).resolve()
        candidates = [target]
        if target.is_dir():
            candidates.extend((target / name).resolve() for name in ("index.html", "index.htm"))
        if any(not candidate.is_relative_to(root) for candidate in candidates):
            self.send_error(404)
            return None
        return super().send_head()

    def list_directory(self, path):
        self.send_error(404)
        return None


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=3000)
    parser.add_argument("--web-root", type=Path)
    parser.add_argument("--sarvam-replies", type=int, choices=range(51), default=0,
                        metavar="0–50", help="Explicit Bulbul attempt limit for this server process")
    args = parser.parse_args()
    handler_class = Local
    if args.web_root is not None:
        if not (args.web_root / "index.html").is_file():
            parser.error("--web-root must contain a built index.html")
        handler_class = partial(Preview, directory=str(args.web_root))
    with ThreadingHTTPServer(("127.0.0.1", args.port), handler_class) as server:
        server.current_weather = CurrentWeather()
        if args.sarvam_replies:
            if not __package__:
                parser.error("Use python3 -m backend.local for hosted replies.")
            from voice_proxy.foreground_tts import BulbulReplies
            try:
                server.voice_replies = BulbulReplies(
                    os.environ.get("SARVAM_API_KEY"), args.sarvam_replies,
                    weather_reply=server.current_weather.spoken_reply,
                )
            except ValueError:
                parser.error("Set a valid SARVAM_API_KEY in the server environment.")
        print(f"Saathi local preview: http://127.0.0.1:{server.server_port}")
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
