#include <metal_stdlib>
using namespace metal;

// Every field is a float4 so the layout always matches Renderer.swift.
struct Panel {                 // sizes in metres, already scaled
    float4 pc, px, py, pn;     // centre + strength, right + half width, up + half height, normal + corner radius
    float4 spot;               // focused button: centre xy, half size
    float4 state;              // hover glow, press squish, bar glow, held
    float4 cursor;             // xy, glow strength, press charge
    float4 look;               // glass amount, content (0 none, 1 live website behind, 2 picture, 3 SBS VR), button roundness, -
    float4 view;               // content: centre xy, half size
    float4 bar;                // centre xy, half size
};
struct Orb { float4 at; float4 tint; };   // centre + radius, colour + strength
struct Uniforms {
    float4 display;            // screen width mm, height mm, lens radius mm, lens focal mm
    float4 centers;            // left eye xy, right eye xy in mm
    float4 warp;               // k1, k2, half eye distance m, room picture distance m
    float4 cam;                // camera focal xy, centre xy, all relative to the picture size
    float4 flags;              // alignment grid, camera ready, vrMode (0 AR, 1 SteamVR, 2 360, 3 360 TB, 4 180 SBS), time
    float4 mood;               // dim, fade in, panel count, bubble count
    float4 reticleDir;         // xyz head-space aim unit vector, w depth in metres
    float4 reticleState;       // alpha, press (0..1), mode (0 air, 1 button, 2 content, 3 move), exitHold (0..1)
    float4 vrX, vrY, vrZ;      // VR dimension rotation columns relative to calibrated horizontal gaze
    float4 worldPos;           // open-world player position (xyz) + timeOfDay (0 day, 1 sunset, 2 aurora night)
    Panel panel[12];           // far to near
    Orb orb[8];
};
struct Vary { float4 position [[position]]; float2 uv; };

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

// Sky Islands VR 360° open-world heightfield (matches WorldEngine.terrainHeight in World.swift).
static float worldHeight(float2 p) {
    float r2 = dot(p,p);
    float base = 1.85*exp(-r2/2600.0);
    float w1 = sin(p.x*0.075)*cos(p.y*0.075)*3.8;
    float w2 = sin(p.x*0.032+1.1)*cos(p.y*0.038-0.7)*5.6;
    float w3 = sin((p.x+p.y)*0.16)*0.85;
    float w4 = cos((p.x*0.7-p.y*1.1)*0.24)*0.45;
    return base+w1+w2+w3+w4;
}
static float3 worldNormal(float2 p) {
    float e = 0.25;
    float hL = worldHeight(p-float2(e,0.0)), hR = worldHeight(p+float2(e,0.0));
    float hD = worldHeight(p-float2(0.0,e)), hU = worldHeight(p+float2(0.0,e));
    return normalize(float3(hL-hR,2.0*e,hD-hU));
}
static float hash21(float2 p) {
    p = fract(p*float2(123.34,456.21));
    p += dot(p,p+45.32);
    return fract(p.x*p.y);
}
static float3 skyColor(float3 rd,float tod,float t) {
    float h = saturate(rd.y);
    int mode = int(tod+0.5);
    float3 sunDir = mode == 1 ? normalize(float3(0.55,0.16,-0.82)) : (mode == 2 ? normalize(float3(-0.45,0.36,-0.82)) : normalize(float3(0.45,0.52,-0.72)));
    float3 zenith = mode == 1 ? float3(0.11,0.12,0.34) : (mode == 2 ? float3(0.015,0.024,0.075) : float3(0.12,0.42,0.88));
    float3 horiz  = mode == 1 ? float3(1.00,0.48,0.22) : (mode == 2 ? float3(0.055,0.095,0.16) : float3(0.68,0.86,0.98));
    float3 col = mix(horiz,zenith,pow(h,0.58));
    float sAmt = max(dot(rd,sunDir),0.0);
    if (mode == 2) {
        float2 sp = rd.xz/max(0.15,rd.y+0.25)*32.0;
        float star = step(0.9965,hash21(floor(sp)));
        float tw = 0.65+0.35*sin(t*3.0+hash21(floor(sp)+7.0)*20.0);
        col += star*tw*smoothstep(0.05,0.35,rd.y)*float3(0.92,0.96,1.0);
        float rib = sin(rd.x*5.0+t*0.35+sin(rd.z*3.0-t*0.25))*0.5+0.5;
        float band = smoothstep(0.08,0.32,rd.y)*(1.0-smoothstep(0.48,0.85,rd.y));
        col += mix(float3(0.10,0.92,0.56),float3(0.48,0.25,0.95),rib)*pow(rib,3.0)*band*0.52;
        col += float3(0.82,0.90,1.0)*smoothstep(0.9985,0.9996,sAmt)*0.9;
    } else {
        float3 sunTint = mode == 1 ? float3(1.0,0.68,0.32) : float3(1.0,0.95,0.80);
        col += sunTint*(pow(sAmt,14.0)*0.45+smoothstep(0.9975,0.9994,sAmt)*1.6);
        if (rd.y > 0.03) {
            float2 cp = rd.xz/(rd.y+0.12)*1.1+float2(t*0.025,t*0.012);
            float cl = sin(cp.x*2.1+sin(cp.y*1.7))*cos(cp.y*2.3-sin(cp.x*1.3));
            float puff = smoothstep(0.18,0.68,cl)*smoothstep(0.03,0.22,rd.y);
            float3 cloudCol = mode == 1 ? float3(1.0,0.72,0.54) : float3(0.98,0.99,1.0);
            col = mix(col,cloudCol,puff*0.58);
        }
    }
    return col;
}
static float3 openWorld(float3 ro,float3 rd,float tod,float t,constant Orb *orbs,int orbCount) {
    int mode = int(tod+0.5);
    float3 sunDir = mode == 1 ? normalize(float3(0.55,0.16,-0.82)) : (mode == 2 ? normalize(float3(-0.45,0.36,-0.82)) : normalize(float3(0.45,0.52,-0.72)));
    float3 fogCol = mode == 1 ? float3(0.92,0.48,0.28) : (mode == 2 ? float3(0.055,0.095,0.16) : float3(0.68,0.86,0.98));
    float3 col = skyColor(rd,tod,t);
    float bestT = 180.0;
    bool hitLand = false;
    bool hitWater = false;

    if (rd.y < -0.001 && ro.y > 0.0) {
        float wt = -ro.y/rd.y;
        if (wt > 0.1 && wt < bestT) { bestT = wt; hitWater = true; }
    }
    float d = 0.6;
    float prevD = 0.6;
    for (int i=0;i<44;i++) {
        float3 p = ro+rd*d;
        float h = p.y-worldHeight(p.xz);
        if (h < 0.0) {
            float lo = prevD, hi = d;
            for (int k=0;k<4;k++) {
                float mid = (lo+hi)*0.5;
                float3 mp = ro+rd*mid;
                if (mp.y-worldHeight(mp.xz) < 0.0) hi = mid; else lo = mid;
            }
            if (hi < bestT) { bestT = hi; hitLand = true; hitWater = false; }
            break;
        }
        prevD = d;
        d += max(0.55,h*0.42+d*0.035);
        if (d > bestT) break;
    }

    if (hitLand) {
        float3 p = ro+rd*bestT;
        float3 n = worldNormal(p.xz);
        float slope = 1.0-n.y;
        float3 grass = mode == 2 ? float3(0.08,0.24,0.18) : float3(0.18,0.56,0.24);
        float3 sand  = mode == 2 ? float3(0.24,0.22,0.20) : float3(0.86,0.77,0.56);
        float3 rock  = mode == 2 ? float3(0.18,0.20,0.26) : float3(0.46,0.44,0.42);
        float3 snow  = mode == 2 ? float3(0.62,0.72,0.88) : float3(0.95,0.97,1.0);
        float3 albedo = mix(sand,grass,smoothstep(0.35,1.35,p.y));
        albedo = mix(albedo,rock,smoothstep(0.18,0.42,slope));
        albedo = mix(albedo,snow,smoothstep(7.4,9.6,p.y)*(1.0-smoothstep(0.32,0.55,slope)));
        float diff = saturate(dot(n,sunDir));
        float amb = mode == 2 ? 0.30 : 0.38;
        float3 sunLight = mode == 1 ? float3(1.0,0.68,0.42) : (mode == 2 ? float3(0.55,0.72,1.0) : float3(1.0,0.96,0.88));
        col = albedo*(amb+diff*sunLight*0.85);
        float fog = 1.0-exp(-bestT*0.0095);
        col = mix(col,fogCol,fog);
    } else if (hitWater) {
        float3 p = ro+rd*bestT;
        float w1 = sin(p.x*1.1+t*1.6)*0.03+cos(p.z*1.3-t*1.2)*0.03;
        float3 wn = normalize(float3(w1,1.0,cos(p.x*0.9-t*1.1)*0.03));
        float fres = pow(1.0-saturate(-dot(rd,wn)),3.5);
        float3 refl = skyColor(reflect(rd,wn),tod,t);
        float3 deep = mode == 1 ? float3(0.06,0.16,0.28) : (mode == 2 ? float3(0.02,0.06,0.12) : float3(0.04,0.34,0.52));
        float spec = pow(saturate(dot(reflect(rd,wn),sunDir)),60.0);
        col = mix(deep,refl,0.28+0.68*fres)+spec*(mode == 1 ? float3(1.0,0.75,0.45) : float3(0.95,0.98,1.0))*0.9;
        float fog = 1.0-exp(-bestT*0.0085);
        col = mix(col,fogCol,fog);
    }

    // Glowing collectible Star Crystals, vertical beacons, and energy pulse orb (`u.orb[0..7]`).
    for (int i=0;i<orbCount;i++) {
        float3 cp = orbs[i].at.xyz;
        float r = max(0.15,orbs[i].at.w);
        float3 oc = ro-cp;
        float b = dot(oc,rd);
        float disc = b*b-dot(oc,oc)+r*r;
        if (disc > 0.0 && b < 0.0) {
            float hitT = -b-sqrt(disc);
            if (hitT > 0.05 && hitT < bestT) {
                float3 n = normalize(oc+rd*hitT);
                float rim = pow(1.0-saturate(-dot(n,rd)),1.8);
                col = mix(orbs[i].tint.rgb*0.75,float3(1.0),0.35+0.65*rim);
                bestT = hitT;
            }
        }
        // Soft vertical light beacon for uncollected crystals (radius >= 0.5m).
        if (r >= 0.5) {
            float2 dXZ = rd.xz;
            float dl = dot(dXZ,dXZ);
            if (dl > 1e-4) {
                float pt = -dot(ro.xz-cp.xz,dXZ)/dl;
                if (pt > 0.5 && pt < bestT) {
                    float py = ro.y+rd.y*pt;
                    if (py > cp.y-1.0 && py < cp.y+18.0) {
                        float perp = length((ro.xz+dXZ*pt)-cp.xz);
                        float beam = exp(-perp*perp*4.2)*exp(-(max(0.0,py-cp.y))*0.10)*0.36;
                        col += orbs[i].tint.rgb*beam;
                    }
                }
            }
        }
    }
    return col;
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

fragment float4 headset(Vary in [[stage_in]],constant Uniforms &u [[buffer(0)]],
    texture2d<float> yTex [[texture(0)]],texture2d<float> cTex [[texture(1)]],
    texture2d<float> soft [[texture(2)]],array<texture2d<float>,12> labels [[texture(3)]],
    array<texture2d<float>,12> media [[texture(15)]]) {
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

    float px = 25.4/460.0/u.display.w;           // size of one screen pixel in view units
    float shift = eye*u.warp.z;

    // Room passthrough, SteamVR full-FOV, OR true spherical 360 / 180 VR Dimension ("another dimension").
    float2 q = uv+float2(shift/u.warp.w,0);
    float2 c = u.cam.zw+float2(q.x,-q.y)*u.cam.xy;
    float3 color = float3(0.010,0.012,0.018);
    if (u.flags.x > 0.5) { // Alignment grid, identical to v0.4.
        float2 cell = abs(fract(uv*6.0+0.5)-0.5);
        float lines = 1.0-smoothstep(0.003,0.014,min(cell.x,cell.y));
        float ring = 1.0-smoothstep(0.001,0.004,abs(length(uv)-0.091));
        float mark = 1.0-smoothstep(0.006,0.009,length(uv));
        float3 result = mix(float3(0.025,0.065,0.115),float3(0.24,0.51,0.65),lines);
        result = mix(result,float3(0.57,1.0,0.88),ring);
        color = mix(result,float3(1.0,0.71,0.18),mark);
        if (u.mood.z < 0.5) return float4(color*mask,1.0);
    } else if (u.flags.z > 0.5) {
        int vrMode = int(u.flags.z+0.5);
        if (vrMode == 1) {
            float2 eyeUV = clamp(float2(uv.x,-uv.y)*0.5+0.5,0.0,1.0);
            float2 sbsUV = float2((eye < 0.0 ? 0.0 : 0.5)+eyeUV.x*0.5,eyeUV.y);
            float edge = 1.0-smoothstep(0.95,1.06,max(abs(uv.x),abs(uv.y)));
            color = media[11].sample(s,sbsUV).rgb*edge;
        } else if (vrMode == 5) {
            float3 localDir = normalize(float3(uv,-1.0));
            float3 wd = normalize(u.vrX.xyz*localDir.x+u.vrY.xyz*localDir.y+u.vrZ.xyz*localDir.z);
            float3 ro = u.worldPos.xyz+u.vrX.xyz*(eye*u.warp.z*2.5);
            color = openWorld(ro,wd,u.worldPos.w,u.flags.w,u.orb,int(u.mood.w));
        } else {
            float3 localDir = normalize(float3(uv,-1.0));
            float3 wd = normalize(u.vrX.xyz*localDir.x+u.vrY.xyz*localDir.y+u.vrZ.xyz*localDir.z);
            float yaw = atan2(wd.x,-wd.z);
            float pitch = asin(clamp(wd.y,-1.0,1.0));
            if (vrMode == 2 || vrMode == 3) {
                constexpr sampler wrapU(filter::linear,address::repeat,address::clamp_to_edge);
                float v = 0.5-pitch/3.14159265;
                float2 sUV = vrMode == 3 ? float2(yaw/6.2831853+0.5,(eye < 0.0 ? 0.0 : 0.5)+v*0.5) : float2(yaw/6.2831853+0.5,v);
                color = media[11].sample(wrapU,sUV).rgb;
            } else {
                float u180 = yaw/3.14159265+0.5;
                float v180 = 0.5-pitch/3.14159265;
                if (u180 >= 0.0 && u180 <= 1.0) {
                    float rim = 1.0-smoothstep(0.46,0.50,abs(u180-0.5));
                    float2 sbs = float2((eye < 0.0 ? 0.0 : 0.5)+clamp(u180,0.0,1.0)*0.5,v180);
                    color = mix(color,media[11].sample(s,sbs).rgb,rim);
                }
            }
        }
    } else {
        float3 room = float3(0.015,0.017,0.022);
        if (u.flags.y > 0.5) {
            float2 mm = min(c,1.0-c);
            float inside = smoothstep(0.0,0.035,min(mm.x,mm.y));
            float beyond = length(max(-mm,0.0));
            room = soft.sample(mirror,c).rgb*0.55*exp(-3.2*beyond);
            if (inside > 0.0) room = mix(room,rgb(yTex,cTex,s,c),inside);
        }
        float twilight = smoothstep(0.10,0.55,u.mood.x)*(1.0-smoothstep(0.65,0.95,u.mood.x));
        float3 roomTint = mix(float3(1.0),float3(1.06,0.95,1.08),twilight);
        color = room*roomTint*(1.0-0.82*u.mood.x);
    }

    float solid = 1.0;                           // 0 where the live website behind shows through
    float3 dir = float3(uv,-1.0);
    float3 from = float3(shift,0,0);

    // Bubbles.
    if (u.flags.x < 0.5 && int(u.flags.z+0.5) != 5) for (int i=0;i<int(u.mood.w);i++) {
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

    // Spatial Vision Pro glass windows, far to near.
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

        if (w.look.x > 0.5 && w.look.w < 0.5) {
            float shade = boxSDF(p-float2(0,-0.022),extent*0.98,w.pn.w);
            float softShadow = boxSDF(p-float2(0,-0.036),extent*0.96,w.pn.w);
            color *= 1.0-(0.30*exp(-max(shade,0.0)*28.0)+0.18*exp(-max(softShadow,0.0)*12.0))*alpha*step(0.0,d+aa);
        }
        float glass = (1.0-smoothstep(-aa,aa,d))*alpha;
        if (glass > 0.0) {
            if (w.look.w > 0.5) {
                float2 v = p-w.view.xy;
                float vd = boxSDF(v,w.view.zw,0.002);
                float holeP = (1.0-smoothstep(-aa,aa,vd))*alpha;
                solid *= 1.0-holeP;
                continue;
            }
            float3 body = 0;
            float cover = glass, hole = 0;
            if (w.look.x > 0.5) {
                float edge = smoothstep(-0.030,0.0,d);
                float2 away = normalize(p+1e-5);
                float2 bend = -away*edge*edge*0.05;
                float3 behind = u.flags.y > 0.5 ? soft.sample(mirror,c+float2(bend.x,-bend.y)).rgb : float3(0.11,0.13,0.17);
                float grey = dot(behind,float3(0.3,0.59,0.11));
                behind = mix(float3(grey),behind,1.25)*(1.0-0.45*u.mood.x);
                body = behind*0.46+float3(0.072,0.080,0.100);
                float height = saturate(p.y/extent.y*0.5+0.5);
                body += 0.060*height*height+0.028*w.state.w;
                float rim = 1.0-smoothstep(0.0,0.0022+aa,abs(d+0.0012));
                float innerBevel = 1.0-smoothstep(0.0,0.007+aa,abs(d+0.0055));
                float lit = saturate(dot(normalize(p/extent+1e-5),normalize(float2(-0.45,1.0)))*0.5+0.5);
                body += rim*(0.15+0.64*lit*lit)+innerBevel*0.065*lit;
            }
            float4 ink = labels[i].sample(crisp,t,bias(-0.6));
            float2 b = p-w.spot.xy;
            float2 bh = w.spot.zw*(1.0+0.055*w.state.x-0.09*w.state.y);
            float bd = boxSDF(b,bh,min(bh.x,bh.y)*w.look.z);
            float fill = (1.0-smoothstep(-aa,aa,bd))*w.state.x;
            float focusRim = (1.0-smoothstep(0.0,0.0030+aa,abs(bd)))*w.state.x;
            if (w.look.x > 0.5) {
                body = body*(1.0-ink.a)+ink.rgb;
                body += fill*(0.18+0.24*w.state.y)+focusRim*0.32+0.10*w.state.x*exp(-max(bd,0.0)*85.0)*(1.0-fill);
                float2 k = p-w.cursor.xy;
                body += 0.055*w.cursor.z*exp(-dot(k,k)*380.0);
            } else {
                float edgeKeep = smoothstep(0.0,0.025,min(min(t.x,1.0-t.x),min(t.y,1.0-t.y)));
                float glow = 0.55*w.state.x*exp(-max(bd,0.0)*75.0)*edgeKeep;
                body = ink.rgb/max(ink.a,0.001)+fill*(0.12+0.25*w.state.y)+focusRim*0.38;
                color += glow*0.48*alpha*(1.0-ink.a);
                cover = saturate(ink.a+focusRim*0.55)*alpha*edgeKeep;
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
        // Bottom grab bar (hidden on Dock until hovered? Dock keeps crisp pill too).
        float2 g = p-w.bar.xy;
        float2 gh = w.bar.zw*float2(1.0+0.18*w.state.z,1.0+0.25*w.state.z);
        float bar = (1.0-smoothstep(-aa,aa,boxSDF(g,gh,gh.y)))*alpha*(0.52+0.44*w.state.z);
        color = mix(color,mix(float3(0.95),float3(0.75,1.0,0.92),w.state.w),bar);
        solid = mix(solid,1.0,bar);
    }

    // Global 3D Stereo Vision Pro Reticle (rendered everywhere: UI buttons, live Web video, PC, and empty air).
    float retAlpha = saturate(u.reticleState.x);
    if (retAlpha > 0.01) {
        float3 target3D = u.reticleDir.xyz*max(0.45,u.reticleDir.w);
        float2 aimUV = (target3D.xy-from.xy)/max(0.25,-target3D.z);
        float r = length(uv-aimUV);
        float pressed = saturate(u.reticleState.y);
        int mode = int(u.reticleState.z+0.5);
        float3 tint = mode == 3 ? float3(0.55,1.0,0.88) : (mode == 1 ? float3(0.98,0.99,1.0) : float3(0.94,0.97,1.0));
        float dotR = mode == 2 ? mix(0.0040,0.0030,pressed) : (mode == 3 ? 0.0054 : mix(0.0046,0.0033,pressed));
        float ringR = mode == 0 ? 0.0105 : (mode == 1 ? mix(0.0115,0.0085,pressed) : (mode == 3 ? 0.0125 : 0.0068));
        float rimDark = (1.0-smoothstep(dotR+px*0.6,dotR+px*2.4,r))*retAlpha*0.50;
        float coreDot = (1.0-smoothstep(dotR-px*1.3,dotR+px*1.3,r))*retAlpha*(mode == 2 ? 0.88 : 0.96);
        float outerRing = (1.0-smoothstep(0.0,px*1.8,abs(r-ringR)))*retAlpha*(mode == 2 ? 0.25 : (mode == 1 ? 0.55 : 0.65));
        float halo = exp(-r*r*9500.0)*retAlpha*(mode == 1 ? 0.26 : 0.14);
        color = mix(color,float3(0.03,0.04,0.06),rimDark);
        color += tint*halo;
        color = mix(color,tint,saturate(coreDot+outerRing));
        solid = mix(solid,1.0,saturate(max(rimDark,max(coreDot,outerRing))+halo*0.5));
    }

    // Hold-Options / Hold-Share Exit Progress Ring centered comfortably at 1.15 m depth.
    float holdP = saturate(u.reticleState.w);
    if (holdP > 0.01) {
        float2 hudUV = (float2(0.0)-from.xy)/1.15;
        float2 hd = uv-hudUV;
        float hr = length(hd);
        float ang = fract((atan2(hd.x,hd.y)+6.2831853)/6.2831853);
        float track = 1.0-smoothstep(0.0020,0.0038,abs(hr-0.024));
        float arc = track*step(ang,holdP);
        float bgCircle = (1.0-smoothstep(0.030,0.032,hr))*0.62;
        color = mix(color,float3(0.05,0.06,0.09),bgCircle);
        color = mix(color,float3(0.45),track*0.35);
        color = mix(color,float3(1.0,0.45,0.42),arc*0.98);
        solid = mix(solid,1.0,saturate(bgCircle+track));
    }

    float noise = fract(52.9829189*fract(dot(in.position.xy,float2(0.06711056,0.00583715))))-0.5;
    // Black outside the lens is solid. Only a live website shows through.
    return float4(saturate(color+noise/255.0)*mask*u.mood.y,1.0-(1.0-solid)*mask);
}
