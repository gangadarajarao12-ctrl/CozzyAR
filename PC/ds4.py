"""Zero-dependency Windows USB HID reader and packet encoder for Sony DualShock 4 (VID 0x054C)."""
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


def parse_ds4_report(data):
    """Decodes one 64-byte DualShock 4 USB HID report (0x01) into a Cozzy PAD packet."""
    if not data or len(data) < 43 or data[0] != 0x01:
        return None
    lx = (data[1] - 127.5) / 127.5
    ly = (127.5 - data[2]) / 127.5
    rx = (data[3] - 127.5) / 127.5
    ry = (127.5 - data[4]) / 127.5

    dx, dy = _DPAD_MAP.get(data[5] & 0x0F, (0, 0))
    l2 = data[8] / 255.0
    r2 = data[9] / 255.0

    t1_down = (data[35] & 0x80) == 0
    t1x = ((data[36] | ((data[37] & 0x0F) << 8)) / 1919.0) * 2.0 - 1.0 if t1_down else 0.0
    t1y = 1.0 - (((((data[37] & 0xF0) >> 4) | (data[38] << 4)) / 942.0) * 2.0) if t1_down else 0.0

    t2_down = (data[39] & 0x80) == 0
    t2x = ((data[40] | ((data[41] & 0x0F) << 8)) / 1919.0) * 2.0 - 1.0 if t2_down else 0.0
    t2y = 1.0 - (((((data[41] & 0xF0) >> 4) | (data[42] << 4)) / 942.0) * 2.0) if t2_down else 0.0

    bits = 0
    if data[5] & 0x20: bits |= 1      # Cross (a)
    if data[5] & 0x40: bits |= 2      # Circle (b)
    if data[5] & 0x10: bits |= 4      # Square (x)
    if data[5] & 0x80: bits |= 8      # Triangle (y)
    if data[6] & 0x01: bits |= 16     # L1
    if data[6] & 0x02: bits |= 32     # R1
    if data[6] & 0x20: bits |= 64     # Options (menu)
    if data[6] & 0x10: bits |= 128    # Share (options)
    if data[7] & 0x02: bits |= 256    # Touchpad Click
    if t1_down:        bits |= 512    # Finger 1 down
    if t2_down:        bits |= 1024   # Finger 2 down
    if data[7] & 0x01: bits |= 2048   # PS Home

    return f"PAD:{lx:.3f},{ly:.3f},{rx:.3f},{ry:.3f},{dx},{dy},{l2:.2f},{r2:.2f},{t1x:.3f},{t1y:.3f},{t2x:.3f},{t2y:.3f},{bits}"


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

    guid = GUID()
    hid.HidD_GetHidGuid(c.byref(guid))
    hinfo = setupapi.SetupDiGetClassDevsW(c.byref(guid), None, None, 0x12)
    invalid = w.HANDLE(-1).value
    if hinfo == invalid:
        return []
    paths = []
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
                if "vid_054c" in path.lower():
                    h = kernel32.CreateFileW(path, 0x80000000, 3, None, 3, 0, None)
                    if h != invalid:
                        attr = HIDD_ATTRIBUTES()
                        attr.Size = c.sizeof(HIDD_ATTRIBUTES)
                        if hid.HidD_GetAttributes(h, c.byref(attr)) and attr.VendorID == SONY_VID and attr.ProductID in DS4_PIDS:
                            paths.append(path)
                        kernel32.CloseHandle(h)
    finally:
        setupapi.SetupDiDestroyDeviceInfoList(hinfo)
    return paths


def pump_ds4(ws, ended, stop, send_fn=None):
    """Streams USB DualShock 4 state packets to Cozzy AR cleanly using overlapped HID reads."""
    if sys.platform != "win32":
        return
    paths = find_ds4_paths()
    if not paths:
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
    # FILE_FLAG_OVERLAPPED = 0x40000000 so reads time out cleanly in <= 100 ms on shutdown.
    h = kernel32.CreateFileW(paths[0], 0x80000000, 3, None, 3, 0x40000000, None)
    if h == invalid:
        return
    ev = kernel32.CreateEventW(None, True, False, None)
    if not ev:
        kernel32.CloseHandle(h)
        return

    print("DualShock 4 USB detected: relaying controls to headset.")
    send = send_fn or ws.send
    buf = (c.c_ubyte * 64)()
    ov = OVERLAPPED()
    ov.hEvent = ev
    last_pkt = None
    last_sent = 0.0

    try:
        while not ended.is_set() and not stop.is_set():
            kernel32.ResetEvent(ev)
            read = w.DWORD()
            ok = kernel32.ReadFile(h, buf, 64, c.byref(read), c.byref(ov))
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
            if read.value < 43:
                continue
            pkt = parse_ds4_report(bytes(buf[:read.value]))
            if not pkt:
                continue
            now = time.monotonic()
            if (pkt != last_pkt and now - last_sent >= 0.014) or (now - last_sent >= 0.25):
                send(pkt)
                last_pkt = pkt
                last_sent = now
    except Exception:
        pass
    finally:
        kernel32.CloseHandle(ev)
        kernel32.CloseHandle(h)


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
    print("PASS ds4 packet encoder and edge cases")
