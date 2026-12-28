@group(2) @binding(0)
var<uniform> iTime: f32;
@group(2) @binding(1)
var<uniform> iResolution: vec2f;
@group(2) @binding(2) var<uniform> slider1: vec4f;
@group(2) @binding(3) var<uniform> slider2: vec4f;
@group(2) @binding(4) var<uniform> slider3: vec4f;
@group(2) @binding(5) var<uniform> slider4: vec4f;
@group(2) @binding(6) var<uniform> slider5: vec4f;

fn noise31(x: vec3f) -> f32 {
    var n = dot(cos(x), cos(x.yzx));
    for (var i = 0; i < 3; i = i + 1) {
        n += dot(cos(x+n), cos(x.yzx+n))*0.2;
    }
    return n;
}

fn rot2(p: vec2f, a: f32) -> vec2f {
    let s = sin(a);
    let c = cos(a);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

fn map(p: vec3f) -> f32 {
    var global_p = p;
    let id1 = round(p.xyx / 4.0);
    let xz = rot2(global_p.xy, tanh(((noise31(id1.xyx)*1.0+tanh(sin(iTime)))*length(p.xy)*0.002)));
    global_p.x = xz.x;
    global_p.y = xz.y;
    let s = 5.0;
    let id = round(global_p / s);
    var local_p = global_p - s*id;
    local_p.x += noise31(id)*1.5;
    local_p.z = global_p.z;
    if noise31(local_p) < 0.99 {
        return 0.3;
    }
    
    return length(local_p) - 1.2;

}

fn normal( p: vec3f) -> vec3f {
    let ep = 0.001;
    let h = vec2f(ep, 0.0);
    return normalize(vec3(
            map(p + h.xyy) - map(p - h.xyy),
            map(p + h.yxy) - map(p - h.yxy),
            map(p + h.yyx) - map(p - h.yyx)
        ));
}

fn cos_s(x: vec3f) -> vec3f {
    return (cos(x) * 0.5) + 0.5;
}
fn color(base: vec3f, scale: vec3f, freq: vec3f, freq_o: vec3f, x: f32) -> vec3f {
    return base + scale * cos_s(freq * x + freq_o);
}
fn star_color(s: f32) -> vec3f {
    return color(slider1.xyz, slider2.xyz, slider3.xyz, slider4.xyz, s);
}
fn rm(ro: vec3f, rd: vec3f) -> vec3f {
    var t = 0.0;

    for(var i = 0; i < 100; i = i + 1) {
        let p = ro + rd * t;

        let d= map(p); 
        if d < 0.001 {
            var n = normal(p);
            
            let id1 = round(p.xyz / 8.0);
            var global_p = p;
            let xz = rot2(global_p.xy, ((noise31(id1)*1.0+iTime)*length(p.xy)*0.2));
            global_p.x = xz.x;
            global_p.y = xz.y;
            let s = 8.0;
            let id = round(global_p / s);

            return star_color(noise31(id * slider1.a*10.0)*7.0) * dot(n, normalize(vec3f(4.0, 4.0, 0.0)))*3.0;
        }
        t += d;
    }

    return vec3f(0.0);
}

@fragment
fn fragment(@location(0) uv: vec2f) -> @location(0) vec4f {
    let ro = vec3f(0.0, slider5.y*3.0, -10.0);
    var rd = vec3f(uv, 1.0);
    rd -= 0.5;
    rd *= 2.0;
    rd.y *= -1.0;
    rd.x *= iResolution.x / iResolution.y;
    rd = normalize(rd);
    let rd_r = rot2(rd.yz, slider5.z);
    rd.y = rd_r.x;
    rd.z = rd_r.y;
    return vec4f(rm(ro, rd), 1.0);
}
