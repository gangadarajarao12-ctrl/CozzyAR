#include <metal_stdlib>
using namespace metal;

// Every field is a float4 so the layout always matches Renderer.swift.
struct Panel {                 // sizes in metres, already scaled
    float4 pc, px, py, pn;     // centre + strength, right + half width, up + half height, normal + corner radius
    float4 spot;               // button under the finger: centre xy, half size
    float4 state;              // glow, press, bar glow, held
    float4 cursor;             // xy, strength, pinched
    float4 look;               // glass amount, content (0 none, 1 live website behind, 2 picture), button roundness, -
    float4 view;               // content: centre xy, half size
    float4 bar;                // centre xy, half size
};
struct Orb { float4 at; float4 tint; };   // centre + radius, colour + strength
struct Uniforms {
    float4 display;    // screen width mm, height mm, lens radius mm, lens focal mm
    float4 centers;    // left eye xy, right eye xy in mm
    float4 warp;       // k1, k2, half eye distance m, room picture distance m
    float4 cam;        // camera focal xy, centre xy, all relative to the picture size
    float4 flags;      // alignment grid, camera ready, depth ready, time
    float4 mood;       // dim, fade in, panel count, bubble count
    float4 hand[2];    // strength, pinched, size, -
    float4 tips[2];    // index xy, thumb xy
    float4 palm;       // xy, radius, progress
    Panel panel[10];   // far to near
    Orb orb[8];
};
struct Vary { float4 position [[position]]; float2 uv; };
constant float2 fieldSpan = float2(0.96,0.72);

vertex Vary fullVertex(uint i [[vertex_id]]) {
    float2 uv = float2(i == 1 ? 2.0 : 0.0, i == 2 ? 2.0 : 0.0);
    return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
}
static float boxSDF(float2 p,float2 extent,float radius) {
    float2 q = abs(p)-extent+radius;
    return length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
}
static float3 rgb(texture2d<float> yTex,texture2d<float> cTex,sampler s,float2 c) {
    float y = yTex.sample(s,c).r;
    float2 k = cTex.sample(s,c).rg-0.5;
    return saturate(float3(y+1.402*k.y,y-0.344136*k.x-0.714136*k.y,y+1.772*k.x));
}

// Small soft copy of the room, used behind the glass and past the camera's edges.
kernel void shrink(texture2d<float> yTex [[texture(0)]],texture2d<float> cTex [[texture(1)]],
                   texture2d<float,access::write> out [[texture(2)]],uint2 id [[thread_position_in_grid]]) {
    constexpr sampler s(filter::linear,address::clamp_to_edge);
    float2 size = float2(out.get_width(),out.get_height());
    float3 sum = 0;
    for (int y=0;y<4;y++) for (int x=0;x<4;x++)
        sum += rgb(yTex,cTex,s,(float2(id)+(float2(x,y)+0.5)*0.25)/size);
    out.write(float4(sum/16.0,1),id);
}
kernel void soften(texture2d<float> in [[texture(0)]],texture2d<float,access::write> out [[texture(1)]],
                   constant float2 &way [[buffer(0)]],uint2 id [[thread_position_in_grid]]) {
    constexpr sampler s(filter::linear,address::clamp_to_edge);
    float2 size = float2(out.get_width(),out.get_height());
    float2 c = (float2(id)+0.5)/size;
    float3 sum = 0; float total = 0;
    for (int i=-4;i<=4;i++) {
        float w = exp(-float(i*i)*0.11);
        sum += in.sample(s,c+way*float(i)*1.5/size).rgb*w; total += w;
    }
    out.write(float4(sum/total,1),id);
}

// Distance to the outline of each hand. Fingers are capsules merged into one soft shape.
struct Bone { float4 ab; float4 r; };
kernel void handShape(constant Bone *bones [[buffer(0)]],constant uint4 &count [[buffer(1)]],
                      texture2d<float,access::write> out [[texture(0)]],uint2 id [[thread_position_in_grid]]) {
    float2 size = float2(out.get_width(),out.get_height());
    float2 p = ((float2(id)+0.5)/size*2.0-1.0)*fieldSpan;
    float2 result = 1.0;
    uint at = 0;
    for (int h=0;h<2;h++) {
        float d = 1.0;
        uint n = h == 0 ? count.x : count.y;
        for (uint i=0;i<n;i++) {
            Bone b = bones[at+i];
            float2 u = b.ab.zw-b.ab.xy;
            float t = saturate(dot(p-b.ab.xy,u)/max(dot(u,u),1e-6));
            float e = length(p-b.ab.xy-u*t)-mix(b.r.x,b.r.y,t);
            float k = b.r.z;
            float m = max(k-abs(d-e),0.0)/k;
            d = min(d,e)-m*m*k*0.25;
        }
        at += n;
        result[h] = d;
    }
    out.write(float4(result,0,1),id);
}

fragment float4 headset(Vary in [[stage_in]],constant Uniforms &u [[buffer(0)]],
    texture2d<float> yTex [[texture(0)]],texture2d<float> cTex [[texture(1)]],
    texture2d<float> soft [[texture(2)]],texture2d<float> shape [[texture(4)]],
    texture2d<float> depth [[texture(5)]],array<texture2d<float>,10> labels [[texture(6)]],
    array<texture2d<float>,10> media [[texture(16)]]) {
    constexpr sampler s(filter::linear,address::clamp_to_edge);
    constexpr sampler mirror(filter::linear,address::mirrored_repeat);
    constexpr sampler crisp(filter::linear,mip_filter::linear,address::clamp_to_edge);

    // The accepted eye model. From a physical spot on the screen to the direction seen through the lens.
    float eye = in.uv.x < 0.5 ? -1.0 : 1.0;
    float2 screen = float2(in.uv.x-0.5,0.5-in.uv.y);
    float2 centerMM = eye < 0 ? u.centers.xy : u.centers.zw;
    float2 localMM = screen*u.display.xy-centerMM;
    float radius = length(localMM);
    if (radius >= u.display.z) return float4(0,0,0,1);
    float mask = 1.0-smoothstep(u.display.z-1.4,u.display.z,radius);
    float2 tangent = localMM/u.display.w;
    float r2 = dot(tangent,tangent);
    float2 uv = tangent*(1.0+r2*(u.warp.x+r2*u.warp.y));

    if (u.flags.x > 0.5) { // Alignment grid, identical to v0.4.
        float2 cell = abs(fract(uv*6.0+0.5)-0.5);
        float lines = 1.0-smoothstep(0.003,0.014,min(cell.x,cell.y));
        float ring = 1.0-smoothstep(0.001,0.004,abs(length(uv)-0.091));
        float mark = 1.0-smoothstep(0.006,0.009,length(uv));
        float3 result = mix(float3(0.025,0.065,0.115),float3(0.24,0.51,0.65),lines);
        result = mix(result,float3(0.57,1.0,0.88),ring);
        return float4(mix(result,float3(1.0,0.71,0.18),mark)*mask,1.0);
    }

    float px = 25.4/460.0/u.display.w;           // size of one screen pixel in view units
    float shift = eye*u.warp.z;

    // Room.
    float2 q = uv+float2(shift/u.warp.w,0);
    float2 c = u.cam.zw+float2(q.x,-q.y)*u.cam.xy;
    float3 room = float3(0.015,0.017,0.022);
    float2 mm = min(c,1.0-c);
    float inside = 0;
    if (u.flags.y > 0.5) {
        inside = smoothstep(0.0,0.035,min(mm.x,mm.y));
        float beyond = length(max(-mm,0.0));
        room = soft.sample(mirror,c).rgb*0.55*exp(-3.2*beyond);
        if (inside > 0.0) room = mix(room,rgb(yTex,cTex,s,c),inside);
    }
    // Cozy twilight evening tint between clear passthrough (0) and cinema black (0.88).
    float twilight = smoothstep(0.10,0.55,u.mood.x)*(1.0-smoothstep(0.65,0.95,u.mood.x));
    float3 roomTint = mix(float3(1.0),float3(1.06,0.95,1.08),twilight);
    float3 color = room*roomTint*(1.0-0.82*u.mood.x);

    float solid = 1.0;                           // 0 where the live website behind shows through
    float3 dir = float3(uv,-1.0);
    float3 from = float3(shift,0,0);

    // Bubbles.
    for (int i=0;i<int(u.mood.w);i++) {
        float3 ray = normalize(dir), o = from-u.orb[i].at.xyz;
        float r = u.orb[i].at.w, h = dot(o,ray), k = h*h-dot(o,o)+r*r;
        if (k <= 0.0 || h >= 0.0) continue;
        float3 n = (o+ray*(-h-sqrt(k)))/r;
        float face = saturate(-dot(n,ray)), rim = pow(1.0-face,2.2);
        float edge = smoothstep(0.0,r*px*70.0,sqrt(k));
        float3 bent = u.flags.y > 0.5 ? soft.sample(mirror,c+n.xy*float2(-0.10,0.10)).rgb : float3(0.2);
        float3 film = 0.5+0.5*cos(6.28318*(rim*1.4+n.y*0.35+float3(0.0,0.33,0.67)));
        float3 ball = mix(color,bent*0.75,0.45)+u.orb[i].tint.rgb*(0.16+0.75*rim)+film*rim*0.40;
        float shine = pow(saturate(dot(n,normalize(float3(-0.45,0.75,0.6)))),46.0);
        ball += shine*0.95+0.25*pow(saturate(dot(n,normalize(float3(0.5,-0.7,0.5)))),20.0);
        color = mix(color,ball,edge*u.orb[i].tint.w);
    }

    // Windows, far to near.
    for (int i=0;i<int(u.mood.z);i++) {
        constant Panel &w = u.panel[i];
        float slope = dot(dir,w.pn.xyz);
        if (slope > -0.02 || w.pc.w < 0.005) continue;
        float along = dot(w.pc.xyz-from,w.pn.xyz)/slope;
        if (along <= 0.0) continue;
        float3 spot = from+dir*along-w.pc.xyz;
        float2 p = float2(dot(spot,w.px.xyz),dot(spot,w.py.xyz));
        float2 extent = float2(w.px.w,w.py.w);
        if (any(abs(p) > extent+0.12)) continue;
        float aa = along*px*1.3, alpha = w.pc.w;
        float d = boxSDF(p,extent,w.pn.w);
        float2 t = p/extent*float2(0.5,-0.5)+0.5;

        if (w.look.x > 0.5) {
            float shade = boxSDF(p-float2(0,-0.022),extent*0.98,w.pn.w);
            float softShadow = boxSDF(p-float2(0,-0.036),extent*0.96,w.pn.w);
            color *= 1.0-(0.28*exp(-max(shade,0.0)*30.0)+0.16*exp(-max(softShadow,0.0)*12.0))*alpha*step(0.0,d+aa);
        }
        float glass = (1.0-smoothstep(-aa,aa,d))*alpha;
        if (glass > 0.0) {
            float3 body = 0;
            float cover = glass, hole = 0;
            if (w.look.x > 0.5) {
                // Bend the soft room a little at the rounded edge, like thick spatial glass.
                float edge = smoothstep(-0.030,0.0,d);
                float2 away = normalize(p+1e-5);
                float2 bend = -away*edge*edge*0.05;
                float3 behind = u.flags.y > 0.5 ? soft.sample(mirror,c+float2(bend.x,-bend.y)).rgb : float3(0.11,0.13,0.17);
                float grey = dot(behind,float3(0.3,0.59,0.11));
                behind = mix(float3(grey),behind,1.25)*(1.0-0.45*u.mood.x);
                body = behind*0.48+float3(0.068,0.075,0.092);
                float height = saturate(p.y/extent.y*0.5+0.5);
                body += 0.055*height*height+0.022*w.state.w;
                float rim = 1.0-smoothstep(0.0,0.0022+aa,abs(d+0.0012));
                float innerBevel = 1.0-smoothstep(0.0,0.007+aa,abs(d+0.0055));
                float lit = saturate(dot(normalize(p/extent+1e-5),normalize(float2(-0.45,1.0)))*0.5+0.5);
                body += rim*(0.12+0.58*lit*lit)+innerBevel*0.055*lit;
            }
            float4 ink = labels[i].sample(crisp,t,bias(-0.6));
            float2 b = p-w.spot.xy;
            float2 bh = w.spot.zw*(1.0+0.05*w.state.x-0.09*w.state.y);
            float bd = boxSDF(b,bh,min(bh.x,bh.y)*w.look.z);
            float fill = (1.0-smoothstep(-aa,aa,bd))*w.state.x;
            if (w.look.x > 0.5) {
                body = body*(1.0-ink.a)+ink.rgb;
                body += fill*(0.16+0.22*w.state.y)+0.09*w.state.x*exp(-max(bd,0.0)*90.0)*(1.0-fill);
                float2 k = p-w.cursor.xy;
                body += 0.07*w.cursor.z*exp(-dot(k,k)*420.0);
            } else {
                // Floating tray + icons without a pane; feather outer quad edge to eliminate hairline clips.
                float edgeKeep = smoothstep(0.0,0.025,min(min(t.x,1.0-t.x),min(t.y,1.0-t.y)));
                float glow = 0.55*w.state.x*exp(-max(bd,0.0)*75.0)*edgeKeep;
                body = ink.rgb/max(ink.a,0.001)+fill*(0.10+0.25*w.state.y);
                color += glow*0.45*alpha*(1.0-ink.a);
                cover = ink.a*alpha*edgeKeep;
            }
            if (w.look.y > 0.5) {
                float2 v = p-w.view.xy;
                float vd = boxSDF(v,w.view.zw,0.010);
                float in2 = 1.0-smoothstep(-aa,aa,vd);
                float3 show = 0;
                if (w.look.y > 2.5) {
                    float2 muv = v/w.view.zw*float2(0.5,-0.5)+0.5;
                    muv.x = (eye < 0.0 ? 0.0 : 0.5) + muv.x*0.5;
                    show = media[i].sample(s,muv).rgb;
                } else if (w.look.y > 1.5) show = media[i].sample(s,v/w.view.zw*float2(0.5,-0.5)+0.5).rgb;
                else hole = in2*glass;
                body = mix(body,show,in2);
            }
            color = mix(color,body,cover);
            solid = mix(solid,1.0,cover);
            solid *= 1.0-hole;
        }
        // Grab bar.
        float2 g = p-w.bar.xy;
        float2 gh = w.bar.zw*float2(1.0+0.16*w.state.z,1.0+0.25*w.state.z);
        float bar = (1.0-smoothstep(-aa,aa,boxSDF(g,gh,gh.y)))*alpha*(0.50+0.42*w.state.z);
        color = mix(color,float3(0.97),bar);
        solid = mix(solid,1.0,bar);
        // Calm Vision Pro-style cursor bead: soft halo + delicate pearl-to-mint dot (no harsh rings).
        float ring = length(p-w.cursor.xy)/along;
        float charge = saturate(w.cursor.w);
        float3 reticleTint = mix(float3(1.0),float3(0.48,1.0,0.85),smoothstep(0.28,0.95,charge));
        float halo = exp(-ring*ring*16000.0)*w.cursor.z*(0.16+0.26*charge)*alpha;
        float dotSize = mix(0.0046,0.0062,charge);
        float centerDot = (1.0-smoothstep(dotSize-px*1.5,dotSize+px*1.5,ring))*w.cursor.z*(0.58+0.38*charge)*alpha;
        color += reticleTint*halo;
        color = mix(color,reticleTint,centerDot);
        solid = mix(solid,1.0,saturate(centerDot+halo*0.5));
    }

    // Hands: clean natural passthrough (no irritating outline wires around the palm).
    // Only soft luminous pinch feedback between thumb & index fingertips.
    float2 fc = q/fieldSpan*0.5+0.5;
    if (all(fc > 0.0) && all(fc < 1.0)) {
        float2 field = shape.sample(s,fc).rg;
        for (int h=0;h<2;h++) {
            float on = u.hand[h].x;
            if (on < 0.01) continue;
            float charge = saturate(u.hand[h].y);
            float size = u.hand[h].z, d = field[h];
            float cover;
            if (u.flags.z > 0.5) {
                // Real distance from LiDAR decides which pixels belong to the hand, tightly hugging the finger capsules
                // so low-res depth cannot smear a background wall block into the thumb-index pinch gap.
                float palmZ = u.hand[h].w;
                float maxHandZ = palmZ > 0.12 ? min(0.95,palmZ+0.08) : 0.78;
                float2 dims = float2(depth.get_width(),depth.get_height());
                float2 g = c*dims-0.5, f = fract(g);
                int2 i = int2(floor(g));
                float w[4] = {(1-f.x)*(1-f.y),f.x*(1-f.y),(1-f.x)*f.y,f.x*f.y};
                cover = 0;
                for (int n=0;n<4;n++) {
                    int2 at = clamp(i+int2(n&1,n>>1),int2(0),int2(dims)-1);
                    float z = depth.read(uint2(at)).r;
                    cover += (z > 0.08 && z < maxHandZ) ? w[n] : 0.0;
                }
                cover = smoothstep(0.35,0.65,cover)*(1.0-smoothstep(size*0.01,size*0.07,d));
            } else cover = 1.0-smoothstep(-0.004,0.004,d);
            float3 own = room*(1.0-0.35*u.mood.x);
            color = mix(color,own,cover*inside*on);
            solid = mix(solid,1.0,cover*inside*on);

            // Soft minimal fingertip glow + luminous bead blooming between thumb & index on pinch.
            float3 tint = mix(float3(0.96,0.98,1.0),float3(0.48,1.0,0.85),smoothstep(0.28,0.96,charge));
            float2 iTip = u.tips[h].xy, tTip = u.tips[h].zw;
            bool bothTips = all(iTip < float2(5.0)) && all(tTip < float2(5.0));
            for (int n=0;n<2;n++) {
                float2 tip = n == 0 ? iTip : tTip;
                float r = length(q-tip);
                float tipGlow = exp(-r*r*3800.0)*on*(0.14+0.20*charge);
                float tipCore = (1.0-smoothstep(0.0032-px,0.0032+px,r))*on*(0.35+0.50*charge);
                color += tint*tipGlow;
                color = mix(color,tint,tipCore);
                solid = mix(solid,1.0,saturate(tipCore));
            }
            if (bothTips && charge > 0.25) {
                float2 mid = (iTip+tTip)*0.5;
                float mr = length(q-mid);
                float bloom = smoothstep(0.25,0.95,charge);
                color += tint*exp(-mr*mr*mix(1200.0,3200.0,bloom))*on*bloom*0.42;
                float beadR = mix(0.0025,0.0058,bloom);
                float bead = (1.0-smoothstep(beadR-px*1.5,beadR+px*1.5,mr))*on*bloom*0.82;
                color = mix(color,tint,bead);
                solid = mix(solid,1.0,bead);
            }
        }
    }
    // Calm translucent arc while an open palm is held still to show/hide apps.
    if (u.palm.w > 0.0) {
        float2 k = q-u.palm.xy;
        float pr = length(k);
        float arcR = u.palm.z*0.82;
        float ring = 1.0-smoothstep(0.0018,0.0018+px*2.2,abs(pr-arcR));
        float turn = fract(atan2(k.x,k.y)/6.2831853+1.0);
        float lead = 1.0-smoothstep(u.palm.w-0.01,u.palm.w+0.02,turn);
        float alphaArc = ring*(0.10+0.68*lead)*smoothstep(0.0,0.18,u.palm.w);
        color += float3(0.75,0.96,0.94)*ring*lead*0.18;
        color = mix(color,float3(0.95,0.99,1.0),alphaArc);
        solid = mix(solid,1.0,alphaArc);
    }

    float noise = fract(52.9829189*fract(dot(in.position.xy,float2(0.06711056,0.00583715))))-0.5;
    // Black outside the lens is solid. Only a live website shows through.
    return float4(saturate(color+noise/255.0)*mask*u.mood.y,1.0-(1.0-solid)*mask);
}
