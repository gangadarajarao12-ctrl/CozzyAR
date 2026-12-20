"""Foreground, view-only, one-client desktop preview for Cozzy AR."""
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

def jpg(image):
    image.thumbnail((1280,720),Image.Resampling.BILINEAR)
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


def share_sound(ws, ended):
    # Only WASAPI loopback of the default output is eligible. Never fall back to a microphone.
    import pyaudiowpatch as pa
    packets = queue.Queue(maxsize=4)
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
                    ws.send(audio_frame(raw,rate,channels))
    except ConnectionClosed:
        return
    except Exception as exc:
        print(f"Windows audio unavailable ({exc}). Video will continue.")


def receiver(token, stop, test=False, sound=False):
    busy = threading.Lock()
    def stream(ws):
        try:
            text = ws.recv(timeout=5)
            if not isinstance(text,str) or not secrets.compare_digest(text.encode(),token.encode()):
                ws.close(1008,"Pairing failed")
                return
            if not busy.acquire(blocking=False):
                ws.close(1008,"Already paired")
                return
            ended = threading.Event()
            thread = None
            try:
                if test:
                    ws.send(audio_frame(struct.pack("<hh",-1234,1234)*960,48000,2))
                    ws.send(jpg(Image.new("RGB",(1920,1080),"navy")))
                    return
                if sound:
                    thread = threading.Thread(target=share_sound,args=(ws,ended),daemon=True)
                    thread.start()
                import mss
                print("Sharing monitor 1. Press Ctrl+C here to stop.")
                with mss.mss() as screen:
                    while not stop.is_set():
                        t = time.monotonic()
                        frame = screen.grab(screen.monitors[1])
                        image = Image.frombytes("RGB",frame.size,frame.bgra,"raw","BGRX")
                        ws.send(jpg(image))
                        stop.wait(max(0,1/24-(time.monotonic()-t)))
            finally:
                ended.set()
                if thread: thread.join(1)
                busy.release()
                if not test: stop.set()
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
    print("PASS TLS loopback, invalid pairing rejected, PCM stereo, mono and surround conversion, synthetic 720p frame decoded")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--bind",help="Local private IPv4 address on your trusted network")
    args = parser.parse_args()
    if args.self_test:
        return selftest()
    if not args.bind: parser.error("Supply --bind with your PC's local network address")
    ip = ipaddress.IPv4Address(args.bind)
    if not any(ip in ipaddress.ip_network(net) for net in ("192.168.0.0/16","10.0.0.0/8","172.16.0.0/12")):
        parser.error("Private LAN addresses only")
    print("This shares the entire first monitor, including notifications. Close sensitive windows.")
    if input("Type SHARE to allow one session: ").strip()!="SHARE": return
    sound = input("Include all Windows output audio and notifications? Type AUDIO or press Enter for silent video: ").strip()=="AUDIO"
    token = secrets.token_urlsafe(24)
    tls,pin,_ = context(str(ip))
    stop = threading.Event()
    with serve(receiver(token,stop,sound=sound),str(ip),8765,ssl=tls,max_size=256,compression=None,close_timeout=2,
               open_timeout=6,origins=[None]) as server:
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
