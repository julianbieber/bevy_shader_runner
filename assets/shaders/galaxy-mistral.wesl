@group(2) @binding(0)
var<uniform> iTime: f32;
@group(2) @binding(1)
var<uniform> iResolution: vec2f;
@group(2) @binding(2) var<uniform> slider1: vec4f;
@group(2) @binding(3) var<uniform> slider2: vec4f;
@group(2) @binding(4) var<uniform> slider3: vec4f;
@group(2) @binding(5) var<uniform> slider4: vec4f;
@group(2) @binding(6) var<uniform> slider5: vec4f;

const WIND: f32 = 2.5;
const ARMS: f32 = 2.0;
const CORE_RADIUS: f32 = 1.5;
const SPIN: f32 = 0.1;
const GALAXY_RADIUS: f32 = 14.0;
const STRETCH: f32 = 0.5 * WIND + sqrt(1.0 + 0.25 * WIND * WIND);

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
    let r = length(p.xz);

    // Unwind the logarithmic spiral: rotate by -WIND * log(r) so that
    // spiral arms become straight radial bars in the unwound space.
    let wind_angle = WIND * log(max(r, CORE_RADIUS) / CORE_RADIUS) + SPIN * iTime;
    var q = p;
    let unwound = rot2(p.xz, wind_angle);
    q.x = unwound.x;
    q.z = unwound.y;

    // Fold the unwound plane into ARMS equal sectors, putting every arm
    // on the +x axis so one star field draws them all.
    let sector = 6.283185 / ARMS;
    let arm_id = round(atan2(q.x, q.z) / sector);
    let folded = rot2(vec2f(q.x, q.z), arm_id * sector);
    q.x = folded.x;
    q.z = folded.y;

    // In unwound space each arm is a straight bar along +x.
    // Tile stars along the bar with log-polar coordinates.
    let arm_r = length(q.xz);
    let arm_a = atan2(q.x, q.z);
    let scale = 6.0 / 3.14;

    var local_p = q;
    local_p.x = fract(log(max(arm_r, 0.001)) * scale) - 0.5;
    local_p.z = fract(arm_a * scale * 3.0) - 0.5;
    let mul = arm_r / scale;
    local_p.y /= mul;

    // Star field along the arm, with the spiral-warp stretch divided out.
    let star = (length(local_p) - 0.12) * mul / STRETCH;

    // Flatten the galaxy into a disc that thins towards the rim.
    let disc = abs(p.y) - 0.25 - 0.8 * exp(-r * 0.25);

    // Central bulge: a flattened sphere at the origin.
    let bulge = length(p * vec3f(1.0, 1.8, 1.0)) - CORE_RADIUS * 1.8;

    // Arms are denser near the bar centreline; fade stars between arms.
    let arm_falloff = 0.5 + 0.5 * cos(arm_a * ARMS * 2.0);
    let d_stars = star + (1.0 - arm_falloff) * 0.5;

    let d = max(min(d_stars, bulge), disc);
    let outer = length(p) - GALAXY_RADIUS;

    return vec4f(max(d, outer), vec3f(arm_id, arm_r, arm_a));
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

// Core stars are warm (yellow-orange), arm stars are cool (blue-white).
fn galaxy_color(id: vec3f, r: f32) -> vec3f {
    let arm_id = id.x;
    let arm_r = id.y;
    let arm_a = id.z;

    let n = noise31(id * slider1.a * 10.0) * 7.0;
    let base = star_color(n);

    // Warm the colour towards the core, cool it along the arms.
    let core_mix = exp(-arm_r * 0.4);
    let warm = vec3f(1.0, 0.8, 0.5);
    let cool = vec3f(0.6, 0.8, 1.0);
    let tint = mix(cool, warm, core_mix);

    // Brighten the core.
    let brightness = 1.0 + 2.0 * exp(-arm_r * 0.8);

    return base * tint * brightness;
}

fn rm(ro: vec3f, rd: vec3f) -> vec3f {
    var t = 0.0;

    for(var i = 0; i < 120; i = i + 1) {
        let p = ro + rd * t;

        let d = map(p);
        if d.x < 0.001 {
            let id = d.yzw;
            let r = length(p.xz);
            return galaxy_color(id, r);
        }
        t += d.x * 0.8;
        if t > 40.0 {
            break;
        }
    }

    return vec3f(0.0);
}

@fragment
fn fragment(@location(0) uv: vec2f) -> @location(0) vec4f {
    let ro = vec3f(0.0, slider5.y*8.0, -14.0);
    var rd = vec3f(uv, 1.0);
    rd -= 0.5;
    rd *= 2.0;
    rd.y *= -1.0;
    rd.x *= iResolution.x / iResolution.y;
    rd = normalize(rd);
    rd = rot((slider5.z-0.5)*10.0, 0.0, 0.0) * rd;
    return vec4f(rm(ro, rd), 1.0);
}
