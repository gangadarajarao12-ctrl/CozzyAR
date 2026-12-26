"""Foreground, one-client desktop or SteamVR session for Cozzy AR."""
import queue, struct
import argparse, ctypes, datetime as dt, io, ipaddress, json, mmap, os, secrets, ssl, subprocess, sys, tempfile, threading, time
from pathlib import Path
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from PIL import Image
from websockets.sync.server import serve
from websockets.exceptions import ConnectionClosed

def context(host):
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Cozzy screen")])
    now = dt.datetime.now(dt.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now-dt.timedelta(minutes=1)).not_valid_after(now+dt.timedelta(hours=2))
            .add_extension(x509.SubjectAlternativeName([x509.IPAddress(ipaddress.IPv4Address(host))]),critical=False)
            .sign(key, hashes.SHA256()))
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    pem = cert.public_bytes(serialization.Encoding.PEM)
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)/"host.pem"
        path.write_bytes(pem + key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,
                                                 serialization.NoEncryption()))
        tls.load_cert_chain(path)
    return tls, cert.fingerprint(hashes.SHA256()).hex(), pem

def jpg(image,stereo=False):
    if not stereo: image.thumbnail((1280,720),Image.Resampling.BILINEAR)
    out = io.BytesIO()
    image.save(out,"JPEG",quality=76)
    return out.getvalue()

def audio_frame(raw, rate, channels):
    if channels < 1 or len(raw) % (2*channels) or rate not in (44100, 48000):
        raise ValueError("Expected PCM16 output at 44.1 or 48 kHz")
    if channels != 2:
        # Mono outputs are duplicated. For surround use the front left and right.
        raw = b"".join(raw[i:i+4] if channels > 1 else raw[i:i+2]*2
                       for i in range(0,len(raw),channels*2))
    return (b"CA04" if rate == 48000 else b"CA44") + raw


def share_sound(ws, ended, send_fn=None):
    # Only WASAPI loopback of the default output is eligible. Never fall back to a microphone.
    import pyaudiowpatch as pa
    packets = queue.Queue(maxsize=4)
    send = send_fn or ws.send
    try:
        with pa.PyAudio() as api:
            device = api.get_default_wasapi_loopback()
            if not device or not device.get("isLoopbackDevice"):
                raise RuntimeError("No loopback device")
            rate, channels = int(device["defaultSampleRate"]), int(device["maxInputChannels"])
            audio_frame(b"",rate,channels)
            def capture(raw, frames, timing, status):
                try:
                    packets.put_nowait(raw)
                except queue.Full:
                    pass
                return (None, pa.paContinue)
            with api.open(format=pa.paInt16,channels=channels,rate=rate,input=True,
                          input_device_index=device["index"],frames_per_buffer=rate//50,
                          stream_callback=capture):
                print("Sharing Windows playback sound.")
                while not ended.is_set():
                    try:
                        raw = packets.get(timeout=0.25)
                    except queue.Empty:
                        continue
                    send(audio_frame(raw,rate,channels))
    except ConnectionClosed:
        return
    except Exception as exc:
        print(f"Windows audio unavailable ({exc}). Video will continue.")


def selected(monitors,number):
    if not 1<=number<len(monitors): raise ValueError("Display unavailable")
    return monitors[number]

def receiver(token, stop, test=False, sound=False, mode="", mock=None, monitor=1, ipd=63, expected=None, relay_pad=True, vr_ctl=None):
    busy = threading.Lock()
    def stream(ws):
        try:
            text = ws.recv(timeout=5)
            if not isinstance(text,str) or not secrets.compare_digest(text.encode(),token.encode()):
                ws.close(1008,"Pairing failed")
                return
            if stop.is_set() or not busy.acquire(blocking=False):
                ws.close(1008,"Already paired")
                return
            ended = threading.Event()
            relay_paused = threading.Event()
            send_lock = threading.Lock()
            def safe_send(payload):
                with send_lock:
                    ws.send(payload)
            thread = inputs = pad_thread = ctl_vr = None
            try:
                if mode in ("CONTROL","VR"): safe_send(mode+"5")
                if mock is not None:
                    from controls import Controls
                    ctl=Controls(mock)
                    try:
                        while True:
                            try:
                                ctl.handle(ws.recv(timeout=0.5))
                            except TimeoutError:
                                break
                    finally: ctl.release()
                    return
                if test:
                    safe_send(audio_frame(struct.pack("<hh",-1234,1234)*960,48000,2))
                    safe_send(jpg(Image.new("RGB",(1920,1080),"navy")))
                    return
                if sound:
                    thread = threading.Thread(target=share_sound,args=(ws,ended,safe_send),daemon=True)
                    thread.start()
                if mode=="VR":
                    import stereo
                    if vr_ctl is not None:
                        ctl_vr = vr_ctl
                    elif sys.platform == "win32":
                        from controls import Controls, ViGEmGamepad, WindowsInput
                        u32 = ctypes.windll.user32
                        rect = {"left": 0, "top": 0, "width": max(1, u32.GetSystemMetrics(0)), "height": max(1, u32.GetSystemMetrics(1))}
                        ctl_vr = Controls(WindowsInput(rect), gamepad=ViGEmGamepad(eager=True), relay_paused=relay_paused)
                    try:
                        stereo.run_vr(ws,ended,stop,jpg,ipd,send_fn=safe_send,on_message=(ctl_vr.handle if ctl_vr else None))
                    finally:
                        if ctl_vr is not None:
                            ctl_vr.release()
                    return
                pad_drv = None
                if mode=="CONTROL":
                    from controls import Controls, ViGEmGamepad, WindowsInput
                    pad_drv = ViGEmGamepad(eager=True)
                if relay_pad and mode == "CONTROL":
                    import ds4
                    pad_thread = threading.Thread(target=ds4.pump_ds4,args=(ws,ended,stop,safe_send,relay_paused,pad_drv),daemon=True)
                    pad_thread.start()
                import mss
                with mss.mss() as screen:
                    target = selected(screen.monitors,monitor)
                    if target != expected: raise ValueError("Display changed, restart sharing")
                    print(f"Sharing monitor {monitor}. Press Ctrl+C here to stop.")
                    if mode=="CONTROL":
                        ctl=Controls(WindowsInput(target),gamepad=pad_drv,relay_paused=relay_paused)
                        inputs=threading.Thread(target=ctl.pump,args=(ws,ended,stop),daemon=True)
                        inputs.start()
                    deadline = time.monotonic()
                    while not stop.is_set() and not ended.is_set():
                        frame = screen.grab(target)
                        image = Image.frombytes("RGB",frame.size,frame.bgra,"raw","BGRX")
                        safe_send(jpg(image))
                        # Short Event.wait calls can round up to a full Windows timer tick.
                        # Sleep to the next frame, without sending a burst after stalls.
                        now = time.monotonic()
                        deadline = max(deadline + 1/30, now)
                        time.sleep(deadline-now)
            finally:
                ended.set()
                if thread: thread.join(1)
                if inputs: inputs.join(1)
                if pad_thread: pad_thread.join(1)
                if not test: stop.set()
                busy.release()
        except (TimeoutError,ConnectionClosed):
            return
    return stream

def selftest():
    from websockets.sync.client import connect
    assert audio_frame(b"ab",44100,1) == b"CA44abab"
    assert audio_frame(b"abcdef",48000,3) == b"CA04abcd"
    host = "127.0.0.1"
    tls, pin, pem = context(host)
    client = ssl.create_default_context(cadata=pem.decode())
    assert len(pin)==64
    token = secrets.token_urlsafe(24)
    with serve(receiver(token,threading.Event(),True),host,0,ssl=tls,compression=None) as server:
        t = threading.Thread(target=server.serve_forever,daemon=True)
        t.start()
        url = "wss://127.0.0.1:"+str(server.socket.getsockname()[1])
        for test_token in ("wrong",token):
            with connect(url,ssl=client,proxy=None) as ws:
                ws.send(test_token)
                try: data = ws.recv(timeout=3)
                except ConnectionClosed as e:
                    assert test_token=="wrong" and e.rcvd.code==1008
                else:
                    assert test_token==token and data==b"CA04"+struct.pack("<hh",-1234,1234)*960
                    assert Image.open(io.BytesIO(ws.recv(timeout=3))).size==(1280,720)
        server.shutdown()
        t.join(2)
    monitors = [{}, {"left":0}, {"left":-1920}]
    assert selected(monitors,2)=={"left":-1920}
    for bad in (0,-1,3):
        try: selected(monitors,bad)
        except ValueError: continue
        raise AssertionError("Unexpected monitor")
    print("PASS selected desktop display and rejected invalid indices")
    import controls, ds4, stereo
    controls.test()
    ds4.test()
    stereo.test()
    assert choose_mode("1") == "CONTROL"
    assert choose_mode("") == "CONTROL"
    assert choose_mode("2") == "VR"
    assert choose_mode("vr") == "VR"
    try:
        choose_mode("9")
    except ValueError:
        pass
    else:
        raise AssertionError("Invalid mode accepted")
    print("PASS interactive Desktop/SteamVR mode selector")
    events=[]
    class Stub:
        def key(self,k): events.append(k)
        def mouse(self,f): events.append(f)
        def move(self,x,y): events.append((x,y))
    with serve(receiver(token,threading.Event(),True,mode="CONTROL",mock=Stub()),host,0,ssl=tls,compression=None) as server:
        t=threading.Thread(target=server.serve_forever,daemon=True)
        t.start()
        with connect("wss://127.0.0.1:"+str(server.socket.getsockname()[1]),ssl=client,proxy=None) as ws:
            ws.send(token)
            assert ws.recv(timeout=3)=="CONTROL5"
            for text in ("hover:10:15","key:q","key:Esc","hold:1:2","move:3:4","key:z"): ws.send(text)
            try: ws.recv(timeout=3)
            except ConnectionClosed: pass
            assert events==[(10,15),"q","Esc",(1,2),2,(3,4),4],events
        server.shutdown()
        t.join(2)
    print("PASS paired input loopback and disconnect release")
    import sys
    if sys.platform=="win32":
        import mmap
        # Isolate this synthetic stream from the actual driver's mapping.
        name=stereo.NAME
        stereo.NAME=name+"Test"+secrets.token_hex(6)
        try:
            finished=threading.Event()
            vr_cmds=[]
            class FakeVRCtl:
                def handle(self,pkt): vr_cmds.append(pkt)
                def release(self): vr_cmds.append("release")
            with serve(receiver(token,finished,mode="VR",vr_ctl=FakeVRCtl()),host,0,ssl=tls,compression=None) as server:
                t=threading.Thread(target=server.serve_forever,daemon=True)
                t.start()
                with connect("wss://127.0.0.1:"+str(server.socket.getsockname()[1]),ssl=client,proxy=None) as ws:
                    ws.send(token)
                    assert ws.recv(timeout=3)=="VR5"
                    ws.send("pose:1,0,0,0,0.02,0,0")
                    ws.send("pad:0.50,-0.25,0.00,0.00,0.00,0.80,1")
                    ws.send("key:Esc")
                    with mmap.mmap(-1,stereo.LENGTH,tagname=stereo.NAME) as mapping:
                        for _ in range(100):
                            if mapping[:4]==b"CA05": break
                            time.sleep(0.005)
                        assert mapping[:4]==b"CA05"
                        assert abs(struct.unpack_from("<f",mapping,28)[0]-0.02)<0.0001
                        pair=Image.new("RGB",(1440,720),"red")
                        pair.paste("blue",(720,0,1440,720))
                        mapping[68]=1
                        mapping[128:]=pair.tobytes("raw","BGRX")
                        struct.pack_into("<I",mapping,64,2)
                        for _ in range(3):
                            eyes=Image.open(io.BytesIO(ws.recv(timeout=2))).convert("RGB")
                            if eyes.getpixel((360,360))[0]>220 and eyes.getpixel((1080,360))[2]>220: break
                        else: raise AssertionError("No binocular frame")
                        assert eyes.size==(1440,720)
                assert finished.wait(2)
                server.shutdown()
                t.join(2)
            assert "pad:0.50,-0.25,0.00,0.00,0.00,0.80,1" in vr_cmds and "key:Esc" in vr_cmds and "release" in vr_cmds, vr_cmds
        finally:
            stereo.NAME=name
        print("PASS VR pose to Windows, stereo JPEG return and disconnect over TLS")
    print("PASS TLS loopback, invalid pairing rejected, PCM stereo, mono and surround conversion, synthetic 720p frame decoded")

def choose_mode(choice):
    c = (choice or "").strip().upper()
    if c in ("", "1", "CONTROL", "DESKTOP"):
        return "CONTROL"
    if c in ("2", "VR", "STEAMVR"):
        return "VR"
    raise ValueError("Choose 1 (My PC Desktop) or 2 (SteamVR 360 VR)")

def _shm_live(name, magic, offset_ms=4, limit_ms=1500):
    if sys.platform != "win32":
        return False
    handle = ctypes.windll.kernel32.OpenFileMappingW(0x0004, False, name)
    if not handle:
        return False
    ctypes.windll.kernel32.CloseHandle(handle)
    try:
        size = max(16, offset_ms + 8)
        m = mmap.mmap(-1, size, tagname=name, access=mmap.ACCESS_READ)
        try:
            if m[:len(magic)] != magic:
                return False
            if len(magic) == 4 and offset_ms == 4:
                stamp = struct.unpack_from("<I", m, offset_ms)[0]
                now_t = ctypes.windll.kernel32.GetTickCount() & 0xFFFFFFFF
                return ((now_t - stamp) & 0xFFFFFFFF) < limit_ms
            stamp64 = struct.unpack_from("<Q", m, offset_ms)[0]
            now64 = ctypes.windll.kernel32.GetTickCount64()
            return stamp64 > 0 and abs(int(now64) - int(stamp64)) < limit_ms
        finally:
            m.close()
    except Exception:
        return False

def is_cozzy_vr_live():
    return _shm_live(r"Local\CozzyStereo05", b"CA05", offset_ms=4, limit_ms=1500)

def is_ds4dualvr_running():
    return _shm_live(r"Local\DS4DualVRBridge_v1", b"DS4V", offset_ms=16, limit_ms=2000)

def find_steamvr_root():
    cfg = Path(os.environ.get("LOCALAPPDATA", "")) / "openvr" / "openvrpaths.vrpath"
    if cfg.is_file():
        try:
            for p in json.loads(cfg.read_text(encoding="utf-8")).get("runtime", []):
                if Path(p).is_dir():
                    return Path(p)
        except Exception:
            pass
    cand = Path(r"C:\Program Files (x86)\Steam\steamapps\common\SteamVR")
    return cand if cand.is_dir() else None

def launch_or_restart_steamvr():
    root = find_steamvr_root()
    if not root:
        return False, "SteamVR install folder not found."
    vrstartup = root / "bin" / "win64" / "vrstartup.exe"
    if not vrstartup.is_file():
        return False, f"vrstartup.exe missing in {root}"
    if sys.platform == "win32":
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        for exe in ("vrserver.exe", "vrmonitor.exe"):
            subprocess.run(["taskkill", "/F", "/IM", exe], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=flags)
        time.sleep(0.6)
    subprocess.Popen([str(vrstartup)], cwd=str(vrstartup.parent))
    return True, "Started SteamVR cleanly."

def show_code(text, vr=False):
    """Shows the pairing line as a QR window (plus live SteamVR & DS4DualVR launch status in VR mode)."""
    try:
        import base64, tkinter, segno
        data = io.BytesIO(); segno.make(text,error="l").save(data,kind="png",scale=9 if not vr else 7,border=4)
        top = tkinter.Tk(); top.title("Cozzy AR -> SteamVR" if vr else "Cozzy AR code")
        top.configure(bg="#0f141c" if vr else "white"); top.attributes("-topmost",True)
        if vr:
            tkinter.Label(top,text="Cozzy AR -> SteamVR VR Mode",bg="#0f141c",fg="#f8fafc",font=("Segoe UI",13,"bold")).pack(padx=16,pady=(12,4))
        picture = tkinter.PhotoImage(data=base64.b64encode(data.getvalue()))
        tkinter.Label(top,image=picture,bg="white",bd=4 if vr else 0).pack(padx=16 if vr else 0,pady=8 if vr else 0)
        if not vr:
            msg = "Open My PC in the headset and look at this code.\nClose this window when your screen appears."
            tkinter.Label(top,text=msg,bg="white",font=("Segoe UI",14)).pack(pady=(0,18))
            top.mainloop()
            return
        lbl_hmd = tkinter.Label(top,text="1. Open Cozzy AR -> My PC -> scan QR.\n2. Wait for 'iPhone Connected' below BEFORE starting SteamVR (avoids Error 108).",
                                bg="#0f141c",fg="#fbbf24",font=("Segoe UI",9,"bold"),justify="center")
        lbl_hmd.pack(padx=16,pady=(0,6))
        lbl_ds4 = tkinter.Label(top,text="Checking DS4 DualVR motion controllers...",bg="#0f141c",fg="#94a3b8",font=("Segoe UI",9))
        lbl_ds4.pack(padx=16,pady=(0,8))
        row = tkinter.Frame(top,bg="#0f141c"); row.pack(pady=(0,12))
        btn_sv = tkinter.Button(row,text="Launch / Restart SteamVR",bg="#059669",fg="#ffffff",relief="flat",
                                font=("Segoe UI",10,"bold"),padx=12,pady=6,state="disabled",command=launch_or_restart_steamvr)
        btn_sv.pack(side="left",padx=6)
        ds4_bat = Path(r"D:\antigravity\DS4DualVR\run_app.bat")
        if ds4_bat.is_file():
            tkinter.Button(row,text="Open DS4DualVR (Motion Hands)",bg="#2563eb",fg="#ffffff",relief="flat",
                           font=("Segoe UI",10,"bold"),padx=12,pady=6,
                           command=lambda: subprocess.Popen(["cmd","/c","start","",str(ds4_bat)],cwd=str(ds4_bat.parent))).pack(side="left",padx=6)
        seen_live = False
        def _poll():
            nonlocal seen_live
            if is_cozzy_vr_live():
                seen_live = True
                lbl_hmd.config(text="iPhone Cozzy VR CONNECTED! Head pose live -> Click 'Launch / Restart SteamVR'.",fg="#34d399")
                btn_sv.config(state="normal",bg="#059669")
            elif seen_live:
                lbl_hmd.config(text="iPhone pose idle — keep Cozzy AR My PC open.",fg="#38bdf8")
            if is_ds4dualvr_running():
                lbl_ds4.config(text="DS4DualVR Motion Controllers: ACTIVE (connect DS4 to PC via USB or BT)",fg="#34d399")
            else:
                lbl_ds4.config(text="Motion VR games need DS4DualVR open + DS4 on PC (or Share+Options for Xbox pad)",fg="#94a3b8")
            top.after(300,_poll)
        top.after(250,_poll)
        top.mainloop()
    except Exception as exc:
        print(f"Could not show the code ({exc}).")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--bind",help="Local private IPv4 address on your trusted network")
    parser.add_argument("--monitor",type=int,default=1)
    parser.add_argument("--game-ipd",type=int,choices=range(55,76),default=63)
    parser.add_argument("--easy",action="store_true",help="Guided menu with QR code for the headset")
    parser.add_argument("--mode",choices=("CONTROL","VR"),help="Preselect CONTROL or VR in easy mode")
    parser.add_argument("--no-pad",action="store_true",help="Disable relaying a PC USB DualShock 4 controller")
    args = parser.parse_args()
    if args.self_test:
        return selftest()
    if not args.bind: parser.error("Supply --bind with your PC's local network address")
    ip = ipaddress.IPv4Address(args.bind)
    if not any(ip in ipaddress.ip_network(net) for net in ("192.168.0.0/16","10.0.0.0/8","172.16.0.0/12")):
        parser.error("Private LAN addresses only")
    print("Only use a private network and a trusted phone. Never share the pairing line.")
    if args.easy:
        if args.mode:
            mode = args.mode
        else:
            print("\nChoose Cozzy AR PC mode:")
            print("  [1] My PC (Desktop screen, mouse/keyboard & Xbox 360 games)  [Enter]")
            print("  [2] SteamVR (360° 3D PC VR games — close SteamVR first)")
            try: mode = choose_mode(input("Select [1 or 2]: "))
            except ValueError as exc: print(exc); return
    else:
        print("Enter for VIEW ONLY. CONTROL permits the paired phone to click, drag and type on this PC.")
        print("VR sends the optional SteamVR display only and receives head pose. Close SteamVR before starting.")
        mode = input("Enter, CONTROL or VR: ").strip()
        if mode not in ("","CONTROL","VR"): return
    if mode=="VR":
        print("This streams SteamVR 360 output. Start SteamVR AFTER your phone scans the QR code.")
        print(f"Game IPD {args.game_ipd} mm. This does not change phone lens settings.")
        expected = None
    else:
        import mss
        with mss.mss() as screen:
            try: expected = selected(screen.monitors,args.monitor)
            except ValueError: parser.error("Display unavailable. Choose another monitor.")
        print(f"Sharing all of monitor {args.monitor} ({expected['width']} x {expected['height']}), including notifications. Close sensitive windows.")
    if args.easy:
        print("Your iPhone will see this session and hear Windows audio for up to one hour.")
        if input("Press Y and Enter to allow it: ").strip().upper()!="Y": return
    elif input("Type SHARE to allow one session: ").strip()!="SHARE": return
    sound = args.easy or input("Include all Windows output audio and notifications? Type AUDIO or press Enter for silent video: ").strip()=="AUDIO"
    token = secrets.token_urlsafe(24)
    tls,pin,_ = context(str(ip))
    stop = threading.Event()
    with serve(receiver(token,stop,sound=sound,mode=mode,monitor=args.monitor,ipd=args.game_ipd,expected=expected,relay_pad=not args.no_pad),str(ip),8765,ssl=tls,max_size=256,compression=None,close_timeout=2,
               open_timeout=6,origins=[None]) as server:
        if args.easy:
            print("Look at the QR code window with Cozzy AR (My PC). Keep this window open; press Ctrl+C to stop.")
            threading.Thread(target=show_code,args=(f"{ip}|{pin}|{token}",mode=="VR"),daemon=True).start()
        else:
            print("Private pairing line for your iPhone only. Keep it secret and minimize this window.")
            print(f"{ip}|{pin}|{token}")
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            stop.wait(3600)
        except KeyboardInterrupt:
            pass
        finally:
            stop.set()
            server.shutdown()
            print("Stopped.")

if __name__=="__main__":
    main()
