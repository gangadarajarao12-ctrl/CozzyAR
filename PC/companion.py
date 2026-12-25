"""Foreground, one-client desktop or SteamVR session for Cozzy AR."""
import queue, struct
import argparse, datetime as dt, io, ipaddress, secrets, ssl, tempfile, threading, time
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

def receiver(token, stop, test=False, sound=False, mode="", mock=None, monitor=1, ipd=63, expected=None, relay_pad=True):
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
            thread = inputs = pad_thread = None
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
                if relay_pad and mode == "CONTROL":
                    import ds4
                    pad_thread = threading.Thread(target=ds4.pump_ds4,args=(ws,ended,stop,safe_send,relay_paused),daemon=True)
                    pad_thread.start()
                if mode=="VR":
                    import stereo
                    stereo.run_vr(ws,ended,stop,jpg,ipd,send_fn=safe_send)
                    return
                import mss
                with mss.mss() as screen:
                    target = selected(screen.monitors,monitor)
                    if target != expected: raise ValueError("Display changed, restart sharing")
                    print(f"Sharing monitor {monitor}. Press Ctrl+C here to stop.")
                    if mode=="CONTROL":
                        from controls import Controls, ViGEmGamepad, WindowsInput
                        ctl=Controls(WindowsInput(target),gamepad=ViGEmGamepad(),relay_paused=relay_paused)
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
            with serve(receiver(token,finished,mode="VR"),host,0,ssl=tls,compression=None) as server:
                t=threading.Thread(target=server.serve_forever,daemon=True)
                t.start()
                with connect("wss://127.0.0.1:"+str(server.socket.getsockname()[1]),ssl=client,proxy=None) as ws:
                    ws.send(token)
                    assert ws.recv(timeout=3)=="VR5"
                    ws.send("pose:1,0,0,0,0.02,0,0")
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

def show_code(text, vr=False):
    """Shows the pairing line as a picture the headset can read. Kept in memory only."""
    try:
        import base64, tkinter, segno
        data = io.BytesIO(); segno.make(text,error="l").save(data,kind="png",scale=9,border=4)
        top = tkinter.Tk(); top.title("Cozzy AR code"); top.configure(bg="white"); top.attributes("-topmost",True)
        picture = tkinter.PhotoImage(data=base64.b64encode(data.getvalue()))
        tkinter.Label(top,image=picture,bg="white").pack()
        msg = ("Open My PC in the headset and look at this code.\nThen close this box and launch SteamVR." if vr
               else "Open My PC in the headset and look at this code.\nClose this window when your screen appears.")
        tkinter.Label(top,text=msg,bg="white",font=("Segoe UI",14)).pack(pady=(0,18))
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
