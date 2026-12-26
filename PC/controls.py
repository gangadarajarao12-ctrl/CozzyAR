"""Input and virtual Xbox 360 gamepad bridge for a paired foreground desktop session."""
import ctypes as c
import math
import sys
import time
from ctypes import wintypes as w

class KEYBDINPUT(c.Structure):
    _fields_ = [('vk',w.WORD),('scan',w.WORD),('flags',w.DWORD),('time',w.DWORD),('extra',c.c_size_t)]
class MOUSEINPUT(c.Structure):
    _fields_ = [('x',w.LONG),('y',w.LONG),('data',w.DWORD),('flags',w.DWORD),('time',w.DWORD),('extra',c.c_size_t)]
class DATA(c.Union):
    _fields_ = [('key',KEYBDINPUT),('mouse',MOUSEINPUT)]
class INPUT(c.Structure):
    _fields_ = [('kind',w.DWORD),('data',DATA)]

NAMED_VKS = {
    "Erase": 0x08, "Tab": 0x09, "Enter": 0x0D, "Shift": 0x10, "Esc": 0x1B, "Space": 0x20,
    "PgUp": 0x21, "PgDn": 0x22, "End": 0x23, "Home": 0x24,
    "Left": 0x25, "Up": 0x26, "Right": 0x27, "Down": 0x28, "Del": 0x2E, "Win": 0x5B,
    "F1": 0x70, "F2": 0x71, "F3": 0x72, "F4": 0x73, "F5": 0x74, "F6": 0x75,
    "F7": 0x76, "F8": 0x77, "F9": 0x78, "F10": 0x79, "F11": 0x7A, "F12": 0x7B,
    "Mute": 0xAD, "VolDown": 0xAE, "VolUp": 0xAF, "PlayPause": 0xB3,
}

COMBO_VKS = {
    "AltTab": (0x12, 0x09),
    "WinTab": (0x5B, 0x09),
    "CtrlC": (0x11, 0x43),
    "CtrlV": (0x11, 0x56),
    "CtrlZ": (0x11, 0x5A),
    "CtrlA": (0x11, 0x41),
    "AltF4": (0x12, 0x73),
    "AltEnter": (0x12, 0x0D),
}


def parse(text):
    """Validates and parses one allowlisted desktop or virtual-gamepad control packet."""
    if not isinstance(text, str) or len(text) > 128:
        return None
    if text.startswith("key:"):
        key = text[4:]
        if key in NAMED_VKS or key in COMBO_VKS:
            return ("key", key)
        if len(key) == 1 and 0x20 <= ord(key) <= 0x7E:
            return ("key", key)
        return None
    if text.startswith("pad:"):
        raw = text[4:].split(",")
        if len(raw) != 7:
            return None
        try:
            vals = [float(v) for v in raw[:6]]
            bits = int(raw[6])
        except ValueError:
            return None
        if not all(math.isfinite(v) for v in vals) or not (0 <= bits <= 0xFFFFFF):
            return None
        lx = max(-1.0, min(1.0, vals[0]))
        ly = max(-1.0, min(1.0, vals[1]))
        rx = max(-1.0, min(1.0, vals[2]))
        ry = max(-1.0, min(1.0, vals[3]))
        l2 = max(0.0, min(1.0, vals[4]))
        r2 = max(0.0, min(1.0, vals[5]))
        return ("pad", lx, ly, rx, ry, l2, r2, bits)
    if text in ("relay:pause", "relay:resume"):
        return (text,)
    parts = text.split(":")
    if len(parts) != 3 or parts[0] not in {"hover", "click", "right", "hold", "move", "release", "up", "down"}:
        return None
    if not all(n.isascii() and n.isdigit() and 0 <= int(n) <= 65535 for n in parts[1:]):
        return None
    return parts[0], int(parts[1]), int(parts[2])


class ViGEmGamepad:
    """Virtual Xbox 360 Controller backed by Nefarius ViGEmBus (eagerly connected when requested)."""
    def __init__(self, eager=False):
        self._pad = None
        self._failed = False
        self._btn_map = None
        if eager:
            self._ensure()

    @property
    def ready(self):
        return self._pad is not None

    def _ensure(self):
        if self._pad is not None:
            return True
        if self._failed:
            return False
        try:
            import vgamepad as vg
            self._pad = vg.VX360Gamepad()
            b = vg.XUSB_BUTTON
            self._btn_map = (
                (1, b.XUSB_GAMEPAD_A),
                (2, b.XUSB_GAMEPAD_B),
                (4, b.XUSB_GAMEPAD_X),
                (8, b.XUSB_GAMEPAD_Y),
                (16, b.XUSB_GAMEPAD_LEFT_SHOULDER),
                (32, b.XUSB_GAMEPAD_RIGHT_SHOULDER),
                (64, b.XUSB_GAMEPAD_START),
                (128, b.XUSB_GAMEPAD_BACK),
                (2048, b.XUSB_GAMEPAD_GUIDE),
                (4096, b.XUSB_GAMEPAD_LEFT_THUMB),
                (8192, b.XUSB_GAMEPAD_RIGHT_THUMB),
                (16384, b.XUSB_GAMEPAD_DPAD_UP),
                (32768, b.XUSB_GAMEPAD_DPAD_DOWN),
                (65536, b.XUSB_GAMEPAD_DPAD_LEFT),
                (131072, b.XUSB_GAMEPAD_DPAD_RIGHT),
            )
            print("Virtual Xbox 360 controller connected via ViGEmBus.")
            return True
        except Exception as exc:
            self._failed = True
            print(f"Virtual Xbox 360 controller unavailable ({exc}). Install ViGEmBus + vgamepad for PC Gamepad mode.")
            return False

    def apply(self, lx, ly, rx, ry, l2, r2, bits):
        if not self._ensure():
            return
        self._pad.left_joystick_float(lx, ly)
        self._pad.right_joystick_float(rx, ry)
        self._pad.left_trigger_float(l2)
        self._pad.right_trigger_float(r2)
        for mask, xbtn in self._btn_map:
            if bits & mask:
                self._pad.press_button(button=xbtn)
            else:
                self._pad.release_button(button=xbtn)
        self._pad.update()

    def reset(self):
        if self._pad is not None:
            self._pad.reset()
            self._pad.update()


class WindowsInput:
    def __init__(self, monitor):
        self.user = c.windll.user32
        self.monitor = monitor
    def emit(self, *events):
        data = (INPUT * len(events))(*events)
        if self.user.SendInput(len(events), data, c.sizeof(INPUT)) != len(events):
            raise OSError("Windows input was blocked")
    def mouse(self, flags, data=0):
        self.emit(INPUT(0, DATA(mouse=MOUSEINPUT(0, 0, data, flags, 0, 0))))
    def key(self, name):
        ext_vks = {0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2E, 0x5B}
        if name in COMBO_VKS:
            mods = COMBO_VKS[name]
            seq = [INPUT(1, DATA(key=KEYBDINPUT(vk, 0, 1 if vk in ext_vks else 0, 0, 0))) for vk in mods]
            seq += [INPUT(1, DATA(key=KEYBDINPUT(vk, 0, (1 if vk in ext_vks else 0) | 2, 0, 0))) for vk in reversed(mods)]
            self.emit(*seq)
            return
        vk = NAMED_VKS.get(name, 0)
        scan = 0 if vk else ord(name)
        flag = (1 if vk in ext_vks else 0) if vk else 4
        def event(up):
            return INPUT(1, DATA(key=KEYBDINPUT(vk, scan, flag | up, 0, 0)))
        self.emit(event(0), event(2))
    def move(self, x, y):
        m = self.monitor
        if not self.user.SetCursorPos(m["left"] + round(x * (m["width"] - 1) / 65535),
                                      m["top"] + round(y * (m["height"] - 1) / 65535)):
            raise OSError("Pointer unavailable")

class Controls:
    def __init__(self, sink, gamepad=None, relay_paused=None):
        self.sink = sink
        self.gamepad = gamepad
        self.relay_paused = relay_paused
        self.pressed = False
        self.last = 0
    def release(self):
        if self.pressed:
            self.sink.mouse(4)
            self.pressed = False
        if self.gamepad is not None:
            self.gamepad.reset()
        if self.relay_paused is not None:
            self.relay_paused.clear()
    def handle(self, text):
        p = parse(text)
        if not p:
            return
        action = p[0]
        if action == "relay:pause":
            if self.relay_paused is not None:
                self.relay_paused.set()
            return
        if action == "relay:resume":
            if self.relay_paused is not None:
                self.relay_paused.clear()
            return
        if action == "pad":
            if self.gamepad is not None:
                self.gamepad.apply(*p[1:])
            return
        if action == "key":
            if not self.pressed:
                self.sink.key(p[1])
            return
        if action == "release":
            if self.pressed:
                self.sink.mouse(4)
                self.pressed = False
            return
        if action == "hover":
            if not self.pressed:
                self.sink.move(*p[1:])
            return
        if action == "move" and not self.pressed:
            return
        if action != "move" and self.pressed:
            return
        self.last = time.monotonic()
        self.sink.move(*p[1:])
        if action in {"hold", "click"}:
            self.pressed = True
            self.sink.mouse(2)
            if action == "click":
                self.sink.mouse(4)
                self.pressed = False
        if action == "right":
            self.sink.mouse(8)
            self.sink.mouse(16)
        if action in {"up", "down"}:
            self.sink.mouse(0x800, 360 if action == "up" else -360)
    def pump(self, ws, done, stop):
        window = time.monotonic()
        count = 0
        try:
            while not done.is_set() and not stop.is_set():
                now = time.monotonic()
                if now - window >= 1:
                    window = now
                    count = 0
                if self.pressed and now - self.last > 0.38:
                    self.sink.mouse(4)
                    self.pressed = False
                try:
                    data = ws.recv(timeout=0.08)
                except TimeoutError:
                    continue
                count += 1
                if count > 480:
                    break
                self.handle(data)
        except Exception:
            pass
        finally:
            done.set()
            self.release()

def test():
    for packet in ["key:Ctrl","key:paste-test","cmd:1:0","move:12:65536","move:1:-1",b"click:1:2",None]:
        assert parse(packet) is None
    assert parse('key:g') == ('key','g')
    class Fake:
        def __init__(self): self.log=[]
        def mouse(self,*p): self.log.append(p)
        def key(self,k): self.log.append(k)
        def move(self,x,y): self.log.append((x,y))
    fake = Fake()
    ctl = Controls(fake)
    for command in ["move:19:22","click:0:65535","hold:20:50","key:z","move:50:70","release:20:40","key:Enter"]:
        ctl.handle(command)
    assert fake.log==[(0,65535),(2,),(4,),(20,50),(2,),(50,70),(4,),"Enter"]
    ctl.handle("hold:0:0")
    ctl.release()
    assert not ctl.pressed and fake.log[-1]==(4,)
    assert c.sizeof(INPUT) in (28,40)

    # New PC Mouse hover, Extended PC Keys/Shortcuts, and Virtual Gamepad forwarding.
    assert parse("hover:1024:2048") == ("hover", 1024, 2048)
    assert parse("key:Esc") == ("key", "Esc")
    assert parse("key:WinTab") == ("key", "WinTab")
    assert parse("key:A") == ("key", "A")
    parsed_pad = parse("pad:0.50,-0.25,0.10,-0.80,0.60,0.90,4113")
    assert parsed_pad is not None and parsed_pad[0] == "pad"

    pad_events = []
    class FakePad:
        def apply(self, lx, ly, rx, ry, l2, r2, bits): pad_events.append(("apply", lx, ly, l2, r2, bits))
        def reset(self): pad_events.append(("reset",))
    ctl2 = Controls(Fake(), gamepad=FakePad())
    ctl2.handle("hover:300:400")
    ctl2.handle("key:Esc")
    ctl2.handle("pad:0.50,-0.25,0.10,-0.80,0.60,0.90,4113")
    ctl2.release()
    assert ctl2.sink.log == [(300, 400), "Esc"], ctl2.sink.log
    assert pad_events == [("apply", 0.5, -0.25, 0.6, 0.9, 4113), ("reset",)], pad_events
    eager_pad = ViGEmGamepad(eager=True)
    if sys.platform == "win32":
        assert eager_pad.ready, "ViGEmGamepad(eager=True) must register Xbox 360 slot immediately on start"
    print("PASS PC input bounds, permitted keys, simulated click, drag, hover, shortcuts and virtual gamepad")
