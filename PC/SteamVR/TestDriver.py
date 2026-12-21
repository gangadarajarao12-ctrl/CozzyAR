"""Test the driver locally against synthetic poses and a D3D11 texture."""
import ctypes
from pathlib import Path
import sys
import time

root=Path(__file__).resolve().parent
sys.path.insert(0,str(root.parent))
import stereo
folder=Path(sys.argv[1]).resolve()
lib=ctypes.CDLL(str(folder/'driver_cozzy.dll'))
lib.HmdDriverFactory.restype=ctypes.c_void_p
err=ctypes.c_int(0)
assert not lib.HmdDriverFactory(b'invalid',ctypes.byref(err))
assert err.value==105
assert lib.HmdDriverFactory(b'IServerTrackedDeviceProvider_004',ctypes.byref(err))
dll=ctypes.CDLL(str(folder/'integration.dll'))
if dll.CheckBridge()!=-1:
    raise RuntimeError("An active VR session already exists. Close it before running the test.")
link=stereo.Stereo(67)
try:
    assert dll.TestGameSpacing()==67
    import struct
    struct.pack_into("<I",link.area,40,90)
    assert dll.TestGameSpacing()==63
    print("PASS optional game IPD and invalid setting fallback")
    link.publish((1,0,0,0,0.07,0.05,0))
    assert dll.CheckBridge()==1
    link.publish((0,0,0,0,0,0,0))
    assert dll.CheckBridge()==0
    link.publish((1,0,0,0,0.07,0.05,0))
    time.sleep(0.55)
    assert dll.CheckBridge()==0
    print("PASS release driver factory, pose handoff, viewport, invalid and stale pose rejection")
    for i in range(3):
        link.publish((1,0,0,0,0,0,0))
        code=dll.TestSharedFrame()
        if code==6 and i==0: continue
        assert code==0, f"Shared frame test failed at stage {code}"
        frame=link.read()
        assert frame and frame.size==(1440,720)
        assert frame.getpixel((360,360))==(255,0,0)
        assert frame.getpixel((1080,360))==(0,0,255)
        assert link.read() is None
    print("PASS D3D11 shared texture, driver Present, stereo mapping, left red and right blue, no duplicate")
finally:
    link.close()
