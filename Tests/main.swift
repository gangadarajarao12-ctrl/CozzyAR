import Foundation
import CoreGraphics
let fallback = viewport(CGSize(width:CGFloat.nan,height:0),scale:0.9)
let landscape = viewport(CGSize(width:1320,height:2868),scale:0.9)
precondition(fallback.width == 1200 && fallback.height == 600)
precondition(landscape.width == 2580 && landscape.height == 1188)
for size in [CGSize(width:0,height:0), CGSize(width:1188,height:2580), CGSize(width:2868,height:1320)] {
    let result = viewport(size,scale:0.66)
    precondition(result.width.isFinite && result.height.isFinite && result.height > 0)
    precondition(result.width > result.height && Int(result.width) % 2 == 0)
}
var spread = Spread()
precondition(spread.ratio(0.2) == 1)
precondition(spread.ratio(0.3) > 1)
precondition(spread.ratio(nil) == 1 && spread.ratio(0.1) == 1)
var filter = PinchFilter()
precondition(!filter.sample(0.23))
precondition(filter.sample(0.21))
precondition(!filter.sample(0.12))
precondition(!filter.sample(nil))
precondition(!filter.sample(0.22))
precondition(!filter.sample(0.6))
precondition(!filter.sample(0.23))
precondition(filter.sample(0.22))
let cues = Cue.parse("1\r\n00:01:00,400 --> 00:01:02,500\r\nA\r\nB\r\n\r\n2\r\nbad --> 0\r\n")
precondition(cues.count == 1 && cues[0].text == "A\nB" && abs(cues[0].start-60.4) < 0.001)
precondition(aimSlot(x:0,y:0,count:7) == 3)
precondition(aimSlot(x:0,y:0.1,count:7) == nil)
precondition(aimSlot(x:Float.nan,y:0,count:7) == nil)
precondition(clockTime(66) == "01:06" && clockTime(.nan) == "--:--")
for i in 0..<6 {
    precondition(aimSlot(x:(Float(i)-2.5)*0.149,y:0,count:6) == i)
}
print("PASS pinch hysteresis, lost landmarks, captions, dock selection, clock")
