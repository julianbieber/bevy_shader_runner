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

fn rot(x: f32, y: f32, z: f32) -> mat3x3f {
    return mat3x3f(1.0, 0.0, 0.0, 0.0, cos(x), -sin(x), 0.0, sin(x), cos(x)) *
           mat3x3f(cos(y), 0.0, -sin(y), 0.0, 1.0, 0.0, -sin(y), 0.0, cos(y)) *
           mat3x3f(cos(z), -sin(z), 0.0, sin(z), cos(z), 0.0, 0.0, 0.0, 1.0);
}
fn rot2(p: vec2f, a: f32) -> vec2f {
    let s = sin(a);
    let c = cos(a);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

fn map(p: vec3f) -> vec4f {
    let outer = length(p) - 10.0;
    let scale = 8.0/3.14;
    var local_p = p;
    local_p *= rot(iTime, p.x, p.y);
    let r = length(local_p.xz);
    let a = atan2(local_p.x, local_p.z);
    local_p.x = ((fract(log(r)*scale))-0.5);
    local_p.z = ((fract(a*scale))-0.5);
    let mul = r / scale;
    local_p.y /= mul;

    local_p *= rot(0.0, p.z*sin(iTime)+p.x*cos(iTime)+p.y,  1.0);
    
    return vec4f(max((length(local_p) - 0.1*a)*mul*0.8, outer), vec3f(round(a+r)));

}

fn normal( p: vec3f) -> vec3f {
    let ep = 0.001;
    let h = vec2f(ep, 0.0);
    return normalize(vec3(
            map(p + h.xyy).x - map(p - h.xyy).x,
            map(p + h.yxy).x - map(p - h.yxy).x,
            map(p + h.yyx).x - map(p - h.yyx).x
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
        if d.x < 0.001 {
            let id = d.yzw;
            // let n = normal(p*rot(iTime, 0.0, 0.0));

            return star_color(noise31(id * slider1.a*10.0)*7.0)*(rot(d.y*iTime, d.z*iTime, d.w*iTime));
            return vec3f(1.0);
        }
        t += d.x;
    }

    return vec3f(0.0);
}

@fragment
fn fragment(@location(0) uv: vec2f) -> @location(0) vec4f {
    let ro = vec3f(0.0, slider5.y*6.0, -10.0);
    var rd = vec3f(uv, 1.0);
    rd -= 0.5;
    rd *= 2.0;
    rd.y *= -1.0;
    rd.x *= iResolution.x / iResolution.y;
    rd = normalize(rd);
    rd = rot((slider5.z-0.5)*10.0, 0.0, 0.0) * rd;
    return vec4f(rm(ro, rd), 1.0);
}
