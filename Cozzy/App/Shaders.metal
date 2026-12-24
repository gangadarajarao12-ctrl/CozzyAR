#include <metal_stdlib>
using namespace metal;

// Every field is a float4 so the layout always matches `Uniforms` in Renderer.swift.
struct Uniforms {
    float4 display;    // screen width mm, height mm, lens radius mm, lens focal mm
    float4 centers;    // left eye xy, right eye xy in mm
    float4 warp;       // k1, k2, half eye distance m, room picture distance m
    float4 cam;        // camera focal xy, centre xy, all relative to the picture size
    float4 flags;      // alignment grid, camera ready, depth ready, time
    float4 mood;       // dim, fade in, -, -
    float4 pc, px, py, pn; // panel centre + alpha, right + half width, up + half height, normal + corner radius
    float4 button;     // centre xy, half size
    float4 bar;        // centre xy, half size
    float4 state;      // button glow, press, bar glow, held
    float4 cursor;     // xy, strength, pinched
    float4 hand[2];    // strength, pinched, size, -
    float4 tips[2];    // index xy, thumb xy
    float4 palm;       // xy, radius, progress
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
    texture2d<float> soft [[texture(2)]],texture2d<float> label [[texture(3)]],
    texture2d<float> shape [[texture(4)]],texture2d<float> depth [[texture(5)]]) {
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
    float3 color = room*(1.0-0.82*u.mood.x);

    // Glass window.
    float3 dir = float3(uv,-1.0);
    float3 from = float3(shift,0,0);
    float slope = dot(dir,u.pn.xyz);
    float along = dot(u.pc.xyz-from,u.pn.xyz)/min(slope,-0.02);
    bool faces = slope < -0.02 && along > 0.0;
    if (faces && u.pc.w > 0.001) {
        float3 spot = from+dir*along-u.pc.xyz;
        float2 p = float2(dot(spot,u.px.xyz),dot(spot,u.py.xyz));
        float2 extent = float2(u.px.w,u.py.w);
        float aa = along*px*1.3;
        float d = boxSDF(p,extent,u.pn.w);
        float alpha = u.pc.w;

        float shade = boxSDF(p-float2(0,-0.022),extent*0.98,u.pn.w);
        color *= 1.0-0.38*alpha*exp(-max(shade,0.0)*26.0)*step(0.0,d+aa);

        float glass = (1.0-smoothstep(-aa,aa,d))*alpha;
        if (glass > 0.0) {
            // Bend the soft room a little at the rounded edge, like thick glass.
            float edge = smoothstep(-0.030,0.0,d);
            float2 away = normalize(p+1e-5);
            float2 bend = -away*edge*edge*0.05;
            float3 behind = u.flags.y > 0.5 ? soft.sample(mirror,c+float2(bend.x,-bend.y)).rgb : float3(0.12,0.14,0.18);
            float grey = dot(behind,float3(0.3,0.59,0.11));
            behind = mix(float3(grey),behind,1.25)*(1.0-0.45*u.mood.x);
            float3 body = behind*0.50+float3(0.085,0.092,0.108);
            float height = saturate(p.y/extent.y*0.5+0.5);
            body += 0.055*height*height+0.02*u.state.w;
            float rim = 1.0-smoothstep(0.0,0.0022+aa,abs(d+0.0012));
            float lit = saturate(dot(normalize(p/extent+1e-5),normalize(float2(-0.45,1.0)))*0.5+0.5);
            body += rim*(0.10+0.55*lit*lit);

            // Button.
            float2 b = p-u.button.xy;
            float2 bh = u.button.zw*(1.0-0.045*u.state.y);
            float bd = boxSDF(b,bh,bh.y);
            float fill = 1.0-smoothstep(-aa,aa,bd);
            float3 key = body+0.13+0.20*u.state.x+0.22*u.state.y;
            float top = (1.0-smoothstep(0.0,0.0016+aa,abs(bd+0.0008)))*(0.12+0.25*saturate(b.y/bh.y*0.5+0.5));
            body = mix(body,key+top,fill);
            body += 0.10*u.state.x*exp(-max(bd,0.0)*70.0)*(1.0-fill);

            // Light under the finger.
            float2 k = p-u.cursor.xy;
            body += 0.10*u.cursor.z*exp(-dot(k,k)*420.0);

            float2 t = p/extent*float2(0.5,-0.5)+0.5;
            float4 ink = label.sample(crisp,t,bias(-0.6));
            body = body*(1.0-ink.a)+ink.rgb;
            color = mix(color,body,glass);
        }
        // Grab bar.
        float2 g = p-u.bar.xy;
        float2 gh = u.bar.zw*float2(1.0+0.16*u.state.z,1.0+0.25*u.state.z);
        float bar = 1.0-smoothstep(-aa,aa,boxSDF(g,gh,gh.y));
        color = mix(color,float3(0.97),bar*alpha*(0.50+0.42*u.state.z));
        // Pointer.
        float ring = length(p-u.cursor.xy);
        float size = mix(0.0085,0.0055,u.cursor.w);
        float dotIn = 1.0-smoothstep(size-aa,size+aa,ring);
        color = mix(color,float3(1.0),dotIn*u.cursor.z*0.62*alpha);
    }

    // Hands. They pass in front of the window and carry a soft outline.
    float2 fc = q/fieldSpan*0.5+0.5;
    if (all(fc > 0.0) && all(fc < 1.0)) {
        float2 field = shape.sample(s,fc).rg;
        for (int h=0;h<2;h++) {
            float on = u.hand[h].x;
            if (on < 0.01) continue;
            float size = u.hand[h].z, d = field[h];
            float cover;
            if (u.flags.z > 0.5) {
                // Real distance from LiDAR decides which pixels belong to the hand.
                float2 dims = float2(depth.get_width(),depth.get_height());
                float2 g = c*dims-0.5, f = fract(g);
                int2 i = int2(floor(g));
                float w[4] = {(1-f.x)*(1-f.y),f.x*(1-f.y),(1-f.x)*f.y,f.x*f.y};
                cover = 0;
                for (int n=0;n<4;n++) {
                    int2 at = clamp(i+int2(n&1,n>>1),int2(0),int2(dims)-1);
                    float z = depth.read(uint2(at)).r;
                    cover += (z > 0.08 && z < 0.78) ? w[n] : 0.0;
                }
                cover = smoothstep(0.35,0.65,cover)*(1.0-smoothstep(size*0.10,size*0.32,d));
            } else cover = 1.0-smoothstep(-0.004,0.004,d);
            float3 own = room*(1.0-0.35*u.mood.x);
            color = mix(color,own,cover*inside*on);

            float3 tint = mix(float3(1.0),float3(0.55,1.0,0.86),u.hand[h].y);
            float line = 1.0-smoothstep(0.0012,0.0012+px*2.2,abs(d));
            color = mix(color,tint,line*on*0.72);
            color += tint*0.13*on*exp(-abs(d)*75.0);
            for (int n=0;n<2;n++) {
                float2 tip = n == 0 ? u.tips[h].xy : u.tips[h].zw;
                float r = length(q-tip), size0 = 0.0095+0.003*u.hand[h].y;
                color += tint*0.30*on*exp(-r*r*1700.0);
                color = mix(color,tint,(1.0-smoothstep(size0-px,size0+px,r))*on*0.95);
            }
        }
    }
    // Progress ring while an open palm is held still.
    if (u.palm.w > 0.0) {
        float2 k = q-u.palm.xy;
        float ring = 1.0-smoothstep(0.004,0.004+px*2.0,abs(length(k)-u.palm.z));
        float turn = fract(atan2(k.x,k.y)/6.2831853+1.0);
        color = mix(color,float3(1.0),ring*(turn < u.palm.w ? 0.95 : 0.22));
    }

    float noise = fract(52.9829189*fract(dot(in.position.xy,float2(0.06711056,0.00583715))))-0.5;
    return float4(saturate(color+noise/255.0)*mask*u.mood.y,1.0);
}
