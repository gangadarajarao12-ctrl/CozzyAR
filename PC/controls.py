"""Input for an explicitly enabled, paired foreground desktop session."""
import ctypes as c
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

def parse(text):
    if not isinstance(text,str) or len(text)>64: return
    if text.startswith("key:"):
        key = text[4:]
        if key in ("Erase","Space","Enter","Tab") or (len(key)==1 and key in "abcdefghijklmnopqrstuvwxyz0123456789-/:;()&@?!.,+_#"):
            return ("key",key)
        return
    parts = text.split(":")
    if len(parts)!=3 or parts[0] not in {"click","right","hold","move","release","up","down"}: return
    if not all(n.isascii() and n.isdigit() and 0<=int(n)<=65535 for n in parts[1:]): return
    return parts[0],int(parts[1]),int(parts[2])

class WindowsInput:
    def __init__(self,monitor):
        self.user = c.windll.user32
        self.monitor = monitor
    def emit(self,*events):
        data = (INPUT*len(events))(*events)
        if self.user.SendInput(len(events),data,c.sizeof(INPUT)) != len(events):
            raise OSError("Windows input was blocked")
    def mouse(self,flags,data=0):
        self.emit(INPUT(0,DATA(mouse=MOUSEINPUT(0,0,data,flags,0,0))))
    def key(self,name):
        vk = {"Erase":8,"Space":32,"Enter":13,"Tab":9}.get(name,0)
        scan = 0 if vk else ord(name)
        flag = 0 if vk else 4
        def event(up):
            return INPUT(1,DATA(key=KEYBDINPUT(vk,scan,flag|up,0,0)))
        self.emit(event(0),event(2))
    def move(self,x,y):
        m = self.monitor
        if not self.user.SetCursorPos(m["left"]+round(x*(m["width"]-1)/65535),
                                      m["top"]+round(y*(m["height"]-1)/65535)):
            raise OSError("Pointer unavailable")

class Controls:
    def __init__(self,sink):
        self.sink = sink
        self.pressed = False
        self.last = 0
    def release(self):
        if self.pressed:
            self.sink.mouse(4)
            self.pressed = False
    def handle(self,text):
        p = parse(text)
        if not p: return
        action = p[0]
        if action == "key":
            if not self.pressed: self.sink.key(p[1])
            return
        if action == "release":
            self.release()
            return
        if action == "move" and not self.pressed: return
        if action != "move" and self.pressed: return
        self.last = time.monotonic()
        self.sink.move(*p[1:])
        if action in {"hold","click"}:
            self.pressed = True
            self.sink.mouse(2)
            if action=="click": self.release()
        if action=="right":
            self.sink.mouse(8)
            self.sink.mouse(16)
        if action in {"up","down"}:
            self.sink.mouse(0x800,360 if action=="up" else -360)
    def pump(self,ws,done,stop):
        window = time.monotonic()
        count = 0
        try:
            while not done.is_set() and not stop.is_set():
                now = time.monotonic()
                if now-window>=1:
                    window = now
                    count = 0
                if self.pressed and now-self.last>0.38: self.release()
                try: data = ws.recv(timeout=0.08)
                except TimeoutError: continue
                count += 1
                if count>90: break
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
    print("PASS PC input bounds, permitted keys, simulated click, drag and release")
