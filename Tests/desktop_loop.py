"""Profile the companion with moving synthetic frames on loopback only."""
import io
from pathlib import Path
import secrets
import ssl
import sys
import threading
import time
from types import SimpleNamespace
from unittest.mock import patch
from PIL import Image, ImageDraw
from websockets.sync.client import connect
from websockets.sync.server import serve

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "PC"))
import companion
import controls


class Screen:
    monitors = [{}, {"left": 0}, {"left": -1920, "top": -100, "width": 1920, "height": 1080}]

    def __init__(self):
        self.frames = []
        for n in range(8):
            image = Image.new("RGB", (1920,1080), "#091b34")
            draw = ImageDraw.Draw(image)
            for y in range(0,1080,15):
                draw.line([(0,y), (1919,y)], fill="#235068", width=2)
            draw.rectangle((n*240,250,n*240+210,850), fill="#ff3010")
            self.frames.append(SimpleNamespace(size=image.size, bgra=image.tobytes("raw","BGRX")))
        self.count = 0

    def __enter__(self):
        return self

    def __exit__(self, *args):
        pass

    def grab(self, area):
        assert area == self.monitors[2]
        frame = self.frames[self.count % 8]
        self.count += 1
        return frame


def run():
    fake = Screen()
    events = []
    # Substitute a recording stub for the Windows API. Never move the pointer.
    pointer = controls.WindowsInput.__new__(controls.WindowsInput)
    pointer.monitor = fake.monitors[2]
    pointer.user = SimpleNamespace(SetCursorPos=lambda x,y: events.append((x,y)) or True)
    pointer.move(0,0)
    pointer.move(65535,65535)
    assert events == [(-1920,-100),(-1,979)]
    host = "127.0.0.1"
    secret = secrets.token_urlsafe(24)
    tls, _, pem = companion.context(host)
    local = ssl.create_default_context(cadata=pem.decode())
    stop = threading.Event()
    handler = companion.receiver(secret, stop, monitor=2, expected=fake.monitors[2])
    stamps = []
    with patch.dict(sys.modules, {"mss": SimpleNamespace(mss=lambda: fake)}):
        with serve(handler, host, 0, ssl=tls, compression=None) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                url = "wss://127.0.0.1:" + str(server.socket.getsockname()[1])
                with connect(url, ssl=local, proxy=None) as client:
                    client.send(secret)
                    for n in range(121):
                        frame = Image.open(io.BytesIO(client.recv(timeout=3)))
                        assert frame.size == (1280,720)
                        assert frame.getpixel((160*(n%8)+60,360))[0] > 210
                        stamps.append(time.perf_counter())
                    stop.set()
            finally:
                stop.set()
                server.shutdown()
                thread.join(2)
    durations = sorted(1000*(b-a) for a,b in zip(stamps,stamps[1:]))
    print("PASS 121 ordered desktop frames, monitor 2 bounds and negative origin")
    print("Local decode intervals p50/p95/p99 in ms", *(round(durations[i],2) for i in [59,113,118]))
    print("Local frames per second", round(120/(stamps[-1]-stamps[0]),2))


if __name__ == "__main__":
    run()
