"""Zero-dependency Windows USB & Bluetooth HID reader and packet encoder for Sony DualShock 4 (VID 0x054C)."""
import ctypes as c
import sys
import time
from ctypes import wintypes as w

SONY_VID = 0x054C
DS4_PIDS = {0x09CC, 0x05C4}  # DualShock 4 v2 & v1

_DPAD_MAP = {
    0: (0, 1),    # N
    1: (1, 1),    # NE
    2: (1, 0),    # E
    3: (1, -1),   # SE
    4: (0, -1),   # S
    5: (-1, -1),  # SW
    6: (-1, 0),   # W
    7: (-1, 1),   # NW
}


def decode_ds4_report(data):
    """Decodes one DualShock 4 USB (0x01) or Bluetooth (0x11) HID report into normalized fields."""
    if not data or len(data) < 10:
        return None
    if data[0] == 0x01:
        off = 0
        if len(data) < 10:
            return None
    elif data[0] == 0x11:
        off = 2
        if len(data) < 45:
            return None
    else:
        return None

    lx = (data[off + 1] - 127.5) / 127.5
    ly = (127.5 - data[off + 2]) / 127.5
    rx = (data[off + 3] - 127.5) / 127.5
    ry = (127.5 - data[off + 4]) / 127.5

    dx, dy = _DPAD_MAP.get(data[off + 5] & 0x0F, (0, 0))
    l2 = data[off + 8] / 255.0 if len(data) > off + 9 else (1.0 if (data[off + 6] & 0x04) else 0.0)
    r2 = data[off + 9] / 255.0 if len(data) > off + 9 else (1.0 if (data[off + 6] & 0x08) else 0.0)

    has_touch = len(data) >= off + 43
    t1_down = has_touch and (data[off + 35] & 0x80) == 0
    t1x = ((data[off + 36] | ((data[off + 37] & 0x0F) << 8)) / 1919.0) * 2.0 - 1.0 if t1_down else 0.0
    t1y = 1.0 - (((((data[off + 37] & 0xF0) >> 4) | (data[off + 38] << 4)) / 942.0) * 2.0) if t1_down else 0.0

    t2_down = has_touch and (data[off + 39] & 0x80) == 0
    t2x = ((data[off + 40] | ((data[off + 41] & 0x0F) << 8)) / 1919.0) * 2.0 - 1.0 if t2_down else 0.0
    t2y = 1.0 - (((((data[off + 41] & 0xF0) >> 4) | (data[off + 42] << 4)) / 942.0) * 2.0) if t2_down else 0.0

    b5, b6, b7 = data[off + 5], data[off + 6], data[off + 7]
    bits = 0
    if b5 & 0x20: bits |= 1      # Cross (a)
    if b5 & 0x40: bits |= 2      # Circle (b)
    if b5 & 0x10: bits |= 4      # Square (x)
    if b5 & 0x80: bits |= 8      # Triangle (y)
    if b6 & 0x01: bits |= 16     # L1
    if b6 & 0x02: bits |= 32     # R1
    if b6 & 0x20: bits |= 64     # Options (menu)
    if b6 & 0x10: bits |= 128    # Share (options)
    if b7 & 0x02: bits |= 256    # Touchpad Click
    if t1_down:   bits |= 512    # Finger 1 down
    if t2_down:   bits |= 1024   # Finger 2 down
    if b7 & 0x01: bits |= 2048   # PS Home
    if b6 & 0x40: bits |= 4096   # L3
    if b6 & 0x80: bits |= 8192   # R3

    return lx, ly, rx, ry, dx, dy, l2, r2, t1x, t1y, t2x, t2y, bits


def vigem_bits(dx, dy, bits):
    """Merges digital D-pad directions with controller button bits for ViGEmGamepad."""
    out = bits & ~1792  # Strip touch-only flags (256/512/1024) not used by X360
    if dy > 0:  out |= 16384
    if dy < 0:  out |= 32768
    if dx < 0:  out |= 65536
    if dx > 0:  out |= 131072
    return out


def _format_pad(dec):
    lx, ly, rx, ry, dx, dy, l2, r2, t1x, t1y, t2x, t2y, bits = dec
    return f"PAD:{lx:.3f},{ly:.3f},{rx:.3f},{ry:.3f},{dx},{dy},{l2:.2f},{r2:.2f},{t1x:.3f},{t1y:.3f},{t2x:.3f},{t2y:.3f},{bits}"


def parse_ds4_report(data):
    """Decodes one DualShock 4 USB (0x01) or Bluetooth (0x11) HID report into a Cozzy PAD packet."""
    dec = decode_ds4_report(data)
    return _format_pad(dec) if dec else None


class LocalRelayState:
    """Switches a PC-connected DualShock 4 cleanly between headset relay and direct local ViGEmBus."""
    def __init__(self):
        self.chord_since = None
        self.chord_fired = False
        self.was_paused = False

    def step(self, data, paused, now, gamepad=None, send_fn=None):
        dec = decode_ds4_report(data)
        if not dec:
            return None
        lx, ly, rx, ry, dx, dy, l2, r2, _, _, _, _, bits = dec
        if paused:
            self.was_paused = True
            chord = (bits & 192) == 192  # Share (128) + Options (64)
            if chord:
                if self.chord_since is None:
                    self.chord_since = now
                    self.chord_fired = False
                elif not self.chord_fired and now - self.chord_since >= 0.80:
                    self.chord_fired = True
                    if gamepad is not None:
                        gamepad.reset()
                    if send_fn is not None:
                        send_fn("CMD:TOGGLE_GAMEPAD")
                    return "local"
            else:
                if (bits & 192) == 0:
                    self.chord_since = None
                    self.chord_fired = False
            if gamepad is not None and not self.chord_fired:
                gamepad.apply(lx, ly, rx, ry, l2, r2, vigem_bits(dx, dy, bits))
            return "local"
        if self.was_paused:
            self.was_paused = False
            self.chord_since = None
            self.chord_fired = False
            if gamepad is not None:
                gamepad.reset()
        return _format_pad(dec)


def find_ds4_paths():
    """Returns Windows HID device paths for any connected Sony DualShock 4 USB controller."""
    if sys.platform != "win32":
        return []
    hid = c.windll.hid
    setupapi = c.windll.setupapi
    kernel32 = c.windll.kernel32

    class GUID(c.Structure):
        _fields_ = [("Data1", w.DWORD), ("Data2", w.WORD), ("Data3", w.WORD), ("Data4", w.BYTE * 8)]

    class SP_DEVIF(c.Structure):
        _fields_ = [("cbSize", w.DWORD), ("InterfaceClassGuid", GUID), ("Flags", w.DWORD), ("Reserved", c.c_size_t)]

    class HIDD_ATTRIBUTES(c.Structure):
        _fields_ = [("Size", w.DWORD), ("VendorID", w.USHORT), ("ProductID", w.USHORT), ("VersionNumber", w.USHORT)]

    class HIDP_CAPS(c.Structure):
        _fields_ = [
            ("Usage", w.USHORT), ("UsagePage", w.USHORT),
            ("InputReportByteLength", w.USHORT), ("OutputReportByteLength", w.USHORT),
            ("FeatureReportByteLength", w.USHORT), ("Reserved", w.USHORT * 17),
            ("NumberLinkCollectionNodes", w.USHORT), ("NumberInputButtonCaps", w.USHORT),
            ("NumberInputValueCaps", w.USHORT), ("NumberInputDataIndices", w.USHORT),
            ("NumberOutputButtonCaps", w.USHORT), ("NumberOutputValueCaps", w.USHORT),
            ("NumberOutputDataIndices", w.USHORT), ("NumberFeatureButtonCaps", w.USHORT),
            ("NumberFeatureValueCaps", w.USHORT), ("NumberFeatureDataIndices", w.USHORT),
        ]

    setupapi.SetupDiGetClassDevsW.restype = w.HANDLE
    setupapi.SetupDiGetClassDevsW.argtypes = [c.POINTER(GUID), w.LPCWSTR, w.HWND, w.DWORD]
    setupapi.SetupDiEnumDeviceInterfaces.restype = w.BOOL
    setupapi.SetupDiEnumDeviceInterfaces.argtypes = [w.HANDLE, w.LPVOID, c.POINTER(GUID), w.DWORD, c.POINTER(SP_DEVIF)]
    setupapi.SetupDiGetDeviceInterfaceDetailW.restype = w.BOOL
    setupapi.SetupDiGetDeviceInterfaceDetailW.argtypes = [w.HANDLE, c.POINTER(SP_DEVIF), w.LPVOID, w.DWORD, c.POINTER(w.DWORD), w.LPVOID]
    setupapi.SetupDiDestroyDeviceInfoList.argtypes = [w.HANDLE]
    kernel32.CreateFileW.restype = w.HANDLE
    kernel32.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE]
    kernel32.CloseHandle.argtypes = [w.HANDLE]
    hid.HidD_GetAttributes.restype = w.BOOL
    hid.HidD_GetAttributes.argtypes = [w.HANDLE, c.POINTER(HIDD_ATTRIBUTES)]
    hid.HidD_GetPreparsedData.restype = w.BOOL
    hid.HidD_GetPreparsedData.argtypes = [w.HANDLE, c.POINTER(w.LPVOID)]
    hid.HidD_FreePreparsedData.restype = w.BOOL
    hid.HidD_FreePreparsedData.argtypes = [w.LPVOID]
    hid.HidP_GetCaps.restype = c.c_long
    hid.HidP_GetCaps.argtypes = [w.LPVOID, c.POINTER(HIDP_CAPS)]

    guid = GUID()
    hid.HidD_GetHidGuid(c.byref(guid))
    hinfo = setupapi.SetupDiGetClassDevsW(c.byref(guid), None, None, 0x12)
    invalid = w.HANDLE(-1).value
    if hinfo == invalid:
        return []
    devices = []
    try:
        devif = SP_DEVIF()
        devif.cbSize = c.sizeof(SP_DEVIF)
        i = 0
        while setupapi.SetupDiEnumDeviceInterfaces(hinfo, None, c.byref(guid), i, c.byref(devif)):
            i += 1
            req = w.DWORD()
            setupapi.SetupDiGetDeviceInterfaceDetailW(hinfo, c.byref(devif), None, 0, c.byref(req), None)
            if req.value <= 4:
                continue
            buf = c.create_string_buffer(req.value)
            c.cast(buf, c.POINTER(w.DWORD))[0] = 8 if c.sizeof(c.c_void_p) == 8 else 6
            if setupapi.SetupDiGetDeviceInterfaceDetailW(hinfo, c.byref(devif), buf, req.value, None, None):
                path = c.wstring_at(c.addressof(buf) + 4)
                low = path.lower()
                if "054c" in low:
                    h = kernel32.CreateFileW(path, 0x80000000, 3, None, 3, 0, None)
                    if h != invalid:
                        attr = HIDD_ATTRIBUTES()
                        attr.Size = c.sizeof(HIDD_ATTRIBUTES)
                        if hid.HidD_GetAttributes(h, c.byref(attr)) and attr.VendorID == SONY_VID and attr.ProductID in DS4_PIDS:
                            is_bt = ("bth" in low) or ("00001124" in low)
                            in_len = 547 if is_bt else 64
                            pp = w.LPVOID()
                            if hid.HidD_GetPreparsedData(h, c.byref(pp)):
                                try:
                                    caps = HIDP_CAPS()
                                    if hid.HidP_GetCaps(pp, c.byref(caps)) == 0x00110000 and caps.InputReportByteLength >= 32:
                                        in_len = int(caps.InputReportByteLength)
                                        if in_len >= 500:
                                            is_bt = True
                                finally:
                                    hid.HidD_FreePreparsedData(pp)
                            devices.append((path, is_bt, in_len))
                        kernel32.CloseHandle(h)
    finally:
        setupapi.SetupDiDestroyDeviceInfoList(hinfo)
    devices.sort(key=lambda item: item[1])
    return devices


def pump_ds4(ws, ended, stop, send_fn=None, paused=None, gamepad=None):
    """Streams USB or Bluetooth DualShock 4 state packets cleanly with hotplug & direct ViGEm Gamepad fallback."""
    if sys.platform != "win32":
        return

    kernel32 = c.windll.kernel32
    class OVERLAPPED(c.Structure):
        _fields_ = [("Internal", c.c_size_t), ("InternalHigh", c.c_size_t), ("Offset", w.DWORD), ("OffsetHigh", w.DWORD), ("hEvent", w.HANDLE)]

    kernel32.CreateFileW.restype = w.HANDLE
    kernel32.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE]
    kernel32.CreateEventW.restype = w.HANDLE
    kernel32.CreateEventW.argtypes = [w.LPVOID, w.BOOL, w.BOOL, w.LPCWSTR]
    kernel32.ReadFile.restype = w.BOOL
    kernel32.ReadFile.argtypes = [w.HANDLE, w.LPVOID, w.DWORD, c.POINTER(w.DWORD), c.POINTER(OVERLAPPED)]
    kernel32.ResetEvent.restype = w.BOOL
    kernel32.ResetEvent.argtypes = [w.HANDLE]
    kernel32.GetOverlappedResult.restype = w.BOOL
    kernel32.GetOverlappedResult.argtypes = [w.HANDLE, c.POINTER(OVERLAPPED), c.POINTER(w.DWORD), w.BOOL]
    kernel32.WaitForSingleObject.restype = w.DWORD
    kernel32.WaitForSingleObject.argtypes = [w.HANDLE, w.DWORD]
    kernel32.CancelIoEx.restype = w.BOOL
    kernel32.CancelIoEx.argtypes = [w.HANDLE, w.LPVOID]
    kernel32.CloseHandle.argtypes = [w.HANDLE]

    invalid = w.HANDLE(-1).value
    send = send_fn or ws.send
    relay = LocalRelayState()
    announced_waiting = False

    while not ended.is_set() and not stop.is_set():
        devices = find_ds4_paths()
        if not devices:
            if not announced_waiting:
                announced_waiting = True
            ended.wait(0.8)
            continue
        announced_waiting = False
        dev_path, is_bt, in_len = devices[0]

        # FILE_FLAG_OVERLAPPED = 0x40000000 so reads time out cleanly in <= 80 ms on shutdown.
        h = kernel32.CreateFileW(dev_path, 0x80000000, 3, None, 3, 0x40000000, None)
        if h == invalid:
            ended.wait(0.8)
            continue
        ev = kernel32.CreateEventW(None, True, False, None)
        if not ev:
            kernel32.CloseHandle(h)
            ended.wait(0.8)
            continue

        print(f"DualShock 4 ({'Bluetooth' if is_bt else 'USB'}) detected: relaying controls to headset / PC Xbox controller.")
        buf = (c.c_ubyte * max(64, in_len))()
        ov = OVERLAPPED()
        ov.hEvent = ev
        last_pkt = None
        last_sent = 0.0

        try:
            while not ended.is_set() and not stop.is_set():
                kernel32.ResetEvent(ev)
                read = w.DWORD()
                ok = kernel32.ReadFile(h, buf, len(buf), c.byref(read), c.byref(ov))
                if not ok:
                    err = kernel32.GetLastError()
                    if err != 997:  # ERROR_IO_PENDING
                        break
                    while not ended.is_set() and not stop.is_set():
                        res = kernel32.WaitForSingleObject(ev, 80)
                        if res == 0:
                            break
                    if ended.is_set() or stop.is_set():
                        kernel32.CancelIoEx(h, c.byref(ov))
                        break
                    if not kernel32.GetOverlappedResult(h, c.byref(ov), c.byref(read), False):
                        break
                if read.value < 10:
                    continue
                now = time.monotonic()
                is_paused = bool(paused is not None and paused.is_set())
                res = relay.step(bytes(buf[:read.value]), is_paused, now, gamepad=gamepad, send_fn=send)
                if not res or res == "local":
                    continue
                if (res != last_pkt and now - last_sent >= 0.014) or (now - last_sent >= 0.25):
                    send(res)
                    last_pkt = res
                    last_sent = now
        except Exception:
            pass
        finally:
            if gamepad is not None and relay.was_paused:
                gamepad.reset()
            kernel32.CloseHandle(ev)
            kernel32.CloseHandle(h)
        if not ended.is_set() and not stop.is_set():
            ended.wait(0.5)


def test():
    # Neutral resting DualShock 4 USB report.
    raw = bytearray(64)
    raw[0] = 0x01
    raw[1:5] = [128, 128, 128, 128]
    raw[5] = 0x08  # neutral hat
    raw[35] = 0x81  # finger 1 up
    raw[39] = 0x82  # finger 2 up
    pkt = parse_ds4_report(raw)
    assert pkt == "PAD:0.004,-0.004,0.004,-0.004,0,0,0.00,0.00,0.000,0.000,0.000,0.000,0", pkt

    # Cross (0x20), Options (0x20 in byte 6), R2=255, D-pad West (6), Touchpad click (0x02 in byte 7),
    # finger 1 touching bottom-right (1919, 942), finger 2 touching top-left (0, 0).
    raw[5] = 0x26  # hat=6 (West), Cross=0x20
    raw[6] = 0x20  # Options
    raw[7] = 0x02  # Touchpad Click
    raw[9] = 255   # Full R2
    raw[35] = 0x01 # finger 1 active
    raw[36] = 1919 & 0xFF
    raw[37] = ((1919 >> 8) & 0x0F) | ((942 & 0x0F) << 4)
    raw[38] = 942 >> 4
    raw[39] = 0x02 # finger 2 active
    raw[40] = 0; raw[41] = 0; raw[42] = 0
    pkt2 = parse_ds4_report(raw)
    # Expected bits: Cross(1) + Options(64) + TouchpadClick(256) + t1_down(512) + t2_down(1024) = 1857
    assert pkt2 == "PAD:0.004,-0.004,0.004,-0.004,-1,0,0.00,1.00,1.000,-1.000,-1.000,1.000,1857", pkt2
    assert parse_ds4_report(b"\x02" * 64) is None

    # Bluetooth 0x11 HID report (78 bytes, payload shifted +2 bytes) + L3 (0x40) & R3 (0x80) in b6.
    bt = bytearray(78)
    bt[0] = 0x11
    bt[1] = 0xC0
    bt[2] = 0x00
    bt[3:7] = [255, 0, 128, 128]  # off=2 -> LX=+1.0, LY=+1.0
    bt[7] = 0x40  # Circle (2), hat=0 (Up -> 0, 1)
    bt[8] = 0x40 | 0x80 | 0x01  # L1(16) + L3(4096) + R3(8192)
    bt[10] = 255  # full L2
    bt[37] = 0x81 # finger 1 up
    bt[41] = 0x82 # finger 2 up
    bt_pkt = parse_ds4_report(bt)
    assert bt_pkt is not None, "Bluetooth 0x11 DS4 report must decode instead of returning None"
    bt_bits = int(bt_pkt.rsplit(",", 1)[1])
    assert (bt_bits & 2) and (bt_bits & 16) and (bt_bits & 4096) and (bt_bits & 8192), bt_pkt

    # Paused relay (PC Gamepad Mode ON) feeds ViGEmGamepad locally and exits cleanly on 0.8s Share+Options hold.
    relay_calls, msgs = [], []
    class FakeLocalPad:
        def apply(self, lx, ly, rx, ry, l2, r2, bits): relay_calls.append(("apply", round(lx, 2), round(ly, 2), bits))
        def reset(self): relay_calls.append(("reset",))
    relay = LocalRelayState()
    raw_up = bytearray(raw)
    raw_up[5] = 0x20  # Cross(1) + D-pad N(16384)
    raw_up[6] = 0x30  # Options(64) + Share(128)
    assert relay.step(raw_up, paused=True, now=1.0, gamepad=FakeLocalPad(), send_fn=msgs.append) == "local"
    assert relay_calls[-1] == ("apply", 0.0, -0.0, 1 + 64 + 128 + 16384), relay_calls
    relay.step(raw_up, paused=True, now=1.85, gamepad=FakeLocalPad(), send_fn=msgs.append)
    assert msgs == ["CMD:TOGGLE_GAMEPAD"], msgs
    print("PASS ds4 packet encoder and edge cases (USB + Bluetooth 0x11 + L3/R3)")
