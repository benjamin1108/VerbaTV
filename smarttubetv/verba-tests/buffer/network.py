"""Loopback-only fixture for the Android VOD refill regression. Run in the ffmpeg output directory."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import re
import time


def delay(track, segment):
    phase = segment % 37
    if phase in (5, 6, 7):
        return 7.15
    if phase in (12, 13):
        return 6.55 if phase == 12 else 2.75
    if phase == 18 and track == 1:
        return 5.70
    if phase == 30 and track == 0:
        return 6.85
    return 0.08


class Stream(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.send_error(405)

    def do_GET(self):
        start = time.monotonic()
        part = re.fullmatch(r"/chunk-stream([01])-(\d+)\.m4s", self.path)
        if not part and self.path not in ("/stream.mpd", "/init-stream0.m4s", "/init-stream1.m4s"):
            self.send_error(404)
            return
        time.sleep(delay(*map(int, part.groups())) if part else 0.08)
        try:
            super().do_GET()
        except (BrokenPipeError, ConnectionResetError):
            return
        print(round(start, 2), self.path, round(time.monotonic() - start, 2), flush=True)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 19377), Stream).serve_forever()
