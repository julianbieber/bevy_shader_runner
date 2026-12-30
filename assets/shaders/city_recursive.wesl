@group(2) @binding(0) var<uniform> iTime: f32;
@group(2) @binding(1) var<uniform> iResolution: vec2f;

fn rot(x: f32, y: f32, z: f32) -> mat3x3f {
    return mat3x3f(1.0, 0.0, 0.0, 0.0, cos(x), -sin(x), 0.0, sin(x), cos(x)) *
           mat3x3f(cos(y), 0.0, -sin(y), 0.0, 1.0, 0.0, -sin(y), 0.0, cos(y)) *
           mat3x3f(cos(z), -sin(z), 0.0, sin(z), cos(z), 0.0, 0.0, 0.0, 1.0);
}

fn map(p: vec3f) -> vec4f {
    var lp = p;
    var s = 5.0;
    var id = round(p/s);
    lp = lp-s*id;
    lp.y = p.y;
    var m = length(lp) - 1.0; 
    let f = lp.y+0.5;
    if f < m {
        return vec4f(f, p);
    }
    return vec4f(m, id);
}

fn rm(ro: vec3f, rd: vec3f) -> vec3f {
    var t = 0.0;
    for (var i = 0; i < 100; i = i + 1) {
        let p = ro + rd * t;

        let d = map(p);
        if d.x < 0.001 {
            return vec3f(abs(sin(d.yzw)));
        }
        t+=d.x;
        
    }

    return vec3f(0.0);
}

@fragment
fn fragment(@location(0) uv: vec2f) -> @location(0) vec4f {
    let ro = vec3f(0.0, 10.0, -2.0);

    var rd = vec3f(uv.x, 0.0, uv.y);
    rd -= 0.5;
    rd *= 2.0;
    rd.z *= iResolution.y/iResolution.x;
    rd.y = -1.0;
    rd = normalize(rd);
    rd *= rot(0.75, 0.0, 0.0);

    return vec4f(rm(ro, rd), 1.0);

}
