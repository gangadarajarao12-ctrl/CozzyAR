"""Per-session pose and frame handoff to the optional local OpenVR driver."""
import ctypes, math, mmap, struct, threading, time
from PIL import Image

NAME = r"Local\CozzyStereo05"
W, H = 1440, 720
LENGTH = 128+W*H*4

def pose(text):
    if not isinstance(text,str) or not text.startswith("pose:") or len(text)>220: return
    try: data = tuple(map(float,text[5:].split(",")))
    except (ValueError,OverflowError): return
    if len(data)!=7 or not all(math.isfinite(x) and abs(x)<=3 for x in data): return
    if abs(sum(x*x for x in data[:4])-1)>0.01: return
    return data

class Stereo:
    def __init__(self,ipd=63):
        if not isinstance(ipd,int) or not 55<=ipd<=75: raise ValueError("Invalid game IPD")
        self.area = mmap.mmap(-1,LENGTH,tagname=NAME)
        self.seq = 0
        self.last = time.monotonic()
        self.frame = 0
        self._lock = threading.Lock()
        self._last_pose = None
        self._last_pose_at = 0.0
        self.area[:128] = bytes(128)
        struct.pack_into("<I",self.area,40,ipd)
    def publish(self,data):
        with self._lock:
            self.seq = (self.seq + 2) & 0xffffffff
            struct.pack_into("<I",self.area,8,self.seq-1)
            struct.pack_into("<7f",self.area,12,*data)
            struct.pack_into("<I",self.area,8,self.seq)
            struct.pack_into("<I",self.area,4,ctypes.windll.kernel32.GetTickCount() & 0xffffffff)
            self.area[:4] = b"CA05"
            self.last = time.monotonic()
            self._last_pose = data
            self._last_pose_at = self.last
    def keepalive(self):
        """Refreshes CA05 liveness timestamp during brief app/compositor stalls while WebSocket is live."""
        with self._lock:
            if self._last_pose is None or time.monotonic() - self._last_pose_at >= 4.5:
                return False
            struct.pack_into("<I",self.area,4,ctypes.windll.kernel32.GetTickCount() & 0xffffffff)
            self.area[:4] = b"CA05"
            return True
    def receive(self,ws,ended,on_message=None):
        try:
            while not ended.is_set():
                try: packet=ws.recv(timeout=0.15)
                except TimeoutError:
                    if time.monotonic()-self.last>4.5: return
                    continue
                if isinstance(packet,str) and not packet.startswith("pose:") and on_message is not None:
                    self.last = time.monotonic()
                    on_message(packet)
                    continue
                data=pose(packet)
                if data is None: return
                self.publish(data)
        except Exception: pass
        finally: ended.set()
    def read(self):
        stamp=struct.unpack_from("<I",self.area,64)[0]
        if stamp==0 or stamp==self.frame or stamp&1: return
        mode = "BGRX" if self.area[68] else "RGBX"
        pixels=self.area[128:]
        if stamp!=struct.unpack_from("<I",self.area,64)[0]: return
        self.frame=stamp
        return Image.frombytes("RGB",(W,H),pixels,"raw",mode)
    def close(self):
        with self._lock:
            self._last_pose = None
            self.area[:4]=bytes(4)
            self.area.close()

def run_vr(ws,ended,stop,jpg,ipd=63,send_fn=None,on_message=None):
    link=Stereo(ipd)
    send = send_fn or ws.send
    worker=threading.Thread(target=link.receive,args=(ws,ended,on_message),daemon=True)
    worker.start()
    try:
        print("Waiting for the SteamVR driver. Start SteamVR now. Keep this window open.")
        sent=0
        last_ka=0
        while not ended.is_set() and not stop.is_set():
            t=time.monotonic()
            if t-last_ka>=0.18:
                link.keepalive()
                last_ka=t
            frame=link.read()
            if frame:
                send(jpg(frame,True))
                sent=t
                time.sleep(max(0,1/60-(time.monotonic()-t)))
            elif t-sent>0.55:
                # A neutral binocular placeholder makes loss of compositor output visible.
                from PIL import ImageDraw
                img=Image.new("RGB",(W,H),(6,12,23))
                pen=ImageDraw.Draw(img)
                for i in (360,1080):
                    pen.text((i,350),"Waiting for SteamVR",anchor="mm",fill="#89edde",font_size=31)
                send(jpg(img,True))
                sent=t
            else: ended.wait(0.003)
    finally:
        ended.set()
        worker.join(1)
        link.close()

def test():
    assert pose("pose:1,0,0,0,0,0,0") == (1,0,0,0,0,0,0)
    for invalid in ["pose:nan,0,0,0,0,0,0","pose:1,0,0,0,4,0,0","pose:0,0,0,0,0,0,0","key:A"]:
        assert pose(invalid) is None
    sname = NAME + "UnitKeepalive"
    orig = NAME
    globals()["NAME"] = sname
    try:
        st = Stereo(63)
        st.publish((1,0,0,0,0,0,0))
        t1 = struct.unpack_from("<I", st.area, 4)[0]
        time.sleep(0.05)
        assert st.keepalive() is True
        t2 = struct.unpack_from("<I", st.area, 4)[0]
        assert t2 >= t1 and st.area[:4] == b"CA05"
        st.close()
    finally:
        globals()["NAME"] = orig
    print("PASS quaternion, position and packet validation")
