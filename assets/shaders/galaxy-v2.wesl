@group(2) @binding(0) var<uniform> iTime: f32;
@group(2) @binding(1) var<uniform> iResolution: vec2f;
@group(2) @binding(2) var<uniform> slider1: vec4f;
@group(2) @binding(3) var<uniform> slider2: vec4f;
@group(2) @binding(4) var<uniform> slider3: vec4f;
@group(2) @binding(5) var<uniform> slider4: vec4f;
@group(2) @binding(6) var<uniform> slider5: vec4f;

const WIND: f32 = 2.5;
const ARMS: f32 = 2.0;
const CORE_RADIUS: f32 = 1.0;
const SPIN: f32 = 0.1;
const GALAXY_RADIUS: f32 = 15.0;
const STRETCH: f32 = 0.5 * WIND + sqrt(1.0 + 0.25 * WIND * WIND);

const STAR_SPACING: f32 = 0.55;
const STAR_SIZE: f32 = 0.05;
const ARM_WIDTH: f32 = 1.8;
const DISC_THICKNESS: f32 = 0.35;
const BULGE_RADIUS: f32 = 2.5;

fn hash1(n: f32) -> f32 {
    return fract(sin(n) * 43758.5453);
}

fn hash3(p: vec3f) -> f32 {
    return fract(sin(dot(p, vec3f(12.9898, 78.233, 45.164))) * 43758.5453);
}

fn rot2(p: vec2f, a: f32) -> vec2f {
    let s = sin(a);
    let c = cos(a);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

fn rot(x: f32, y: f32, z: f32) -> mat3x3f {
    return mat3x3f(1.0, 0.0, 0.0, 0.0, cos(x), -sin(x), 0.0, sin(x), cos(x)) *
           mat3x3f(cos(y), 0.0, -sin(y), 0.0, 1.0, 0.0, sin(y), 0.0, cos(y)) *
           mat3x3f(cos(z), -sin(z), 0.0, sin(z), cos(z), 0.0, 0.0, 0.0, 1.0);
}

// World space -> unwound space. Rotates each point around the vertical axis
// by -WIND * log(r), so logarithmic spiral arms become straight radial bars.
// Inside CORE_RADIUS the angle is constant: the core is rigidly rotated.
fn unwind_spiral(p: vec3f) -> vec3f {
    let r = length(p.xz);
    let angle = WIND * log(max(r, CORE_RADIUS) / CORE_RADIUS) + SPIN * iTime;
    let rotated = rot2(p.xz, angle);
    return vec3f(rotated.x, p.y, rotated.y);
}

// Unwound space -> folded space. Rounds the polar angle to the nearest
// multiple of 2*PI/ARMS and rotates back, putting every arm on the +x axis.
fn fold_arms(p: vec3f) -> vec3f {
    let sector = 6.283185 / ARMS;
    let arm_id = round(atan2(p.x, p.z) / sector);
    let rotated = rot2(vec2f(p.x, p.z), arm_id * sector);
    return vec3f(rotated.x, p.y, rotated.y);
}

// Domain repetition: places a sphere at every lattice point of a grid with
// the given spacing, from a single evaluation. Returns the distance in .x
// and the instance id in .yzw for per-star colour variation.
// Stars are identical spheres, so the field stays exact without neighbour
// checks; variation comes from colour only.
fn star_field(p: vec3f, spacing: f32, size: f32) -> vec4f {
    let id = round(p / spacing);
    let local = p - spacing * id;
    return vec4f(length(local) - size, id);
}

// Smooth falloff that pushes the distance up outside the arm volume,
// hiding stars between the arms without hard edges.
fn arm_falloff(q: vec3f) -> f32 {
    let across = max(0.0, abs(q.z) - ARM_WIDTH) * 3.0;
    let vertical = max(0.0, abs(q.y) - DISC_THICKNESS * exp(-q.x * 0.15)) * 3.0;
    let inner = max(0.0, CORE_RADIUS - q.x) * 2.0;
    let outer = max(0.0, q.x - GALAXY_RADIUS) * 2.0;
    return across + vertical + inner + outer;
}

fn map(p: vec3f) -> vec4f {
    // --- Spiral arms ---
    // Transform into folded space where the arm is a straight bar along +x.
    let q = fold_arms(unwind_spiral(p));

    // Tile stars along the bar, then push them out of the inter-arm space.
    let stars = star_field(q, STAR_SPACING, STAR_SIZE);
    let arm = (stars.x + arm_falloff(q)) / STRETCH;

    // --- Central bulge ---
    // Dense star field inside a flattened sphere at the origin.
    // No spiral warp here (r < CORE_RADIUS means rigid rotation only),
    // so no stretch correction.
    let bulge_stars = star_field(p, STAR_SPACING * 0.6, STAR_SIZE * 1.3);
    let bulge_env = length(p * vec3f(1.0, 1.6, 1.0)) - BULGE_RADIUS;
    let bulge = max(bulge_stars.x, bulge_env);

    // --- Combine ---
    let d = min(arm, bulge);
    let outer = length(p) - GALAXY_RADIUS;

    // Determine which component is closer and compute per-star colour data.
    let is_arm = arm < bulge;
    let full_id = select(bulge_stars.yzw, stars.yzw, is_arm);

    // Single hash seed for per-star colour variation (constant within sphere).
    let color_seed = hash3(full_id);

    // Per-star galactic radius from the star CENTRE, not the hit point,
    // so the colour stays constant across each sphere's surface.
    // Arm: x position of the star centre in folded space (radial along bar).
    // Bulge: distance of the star centre from the origin in world space.
    let arm_radius = stars.y * STAR_SPACING;
    let bulge_center = bulge_stars.yzw * STAR_SPACING * 0.6;
    let bulge_radius = length(bulge_center.xz);
    let color_radius = select(bulge_radius, arm_radius, is_arm);

    return vec4f(max(d, outer), color_seed, color_radius, 0.0);
}

// Colour a star from its per-star seed and centre radius.
// Each channel gets an independent hash so neighbouring stars have distinct
// colours. The radius comes from the star centre, keeping the tint constant
// across the sphere's surface.
fn star_color(seed: f32, radius: f32) -> vec3f {
    let h_r = hash1(seed + 0.0);
    let h_g = hash1(seed + 17.0);
    let h_b = hash1(seed + 42.0);
    let h_bright = hash1(seed + 99.0);

    // Base colour: slider base plus independent per-channel variation.
    let base = slider1.xyz + slider2.xyz * vec3f(h_r, h_g, h_b);

    // Radial tint: warm towards the core, cool along the arms.
    let core_mix = exp(-radius * 0.35);
    let warm = vec3f(1.0, 0.75, 0.45);
    let cool = vec3f(0.55, 0.75, 1.0);
    let tint = mix(cool, warm, core_mix);

    // Core is brighter; per-star brightness variation.
    let brightness = (0.3 + 1.5 * exp(-radius * 0.5)) * (0.4 + 1.2 * h_bright);

    return base * tint * brightness;
}

fn rm(ro: vec3f, rd: vec3f) -> vec3f {
    var t = 0.0;
    for (var i = 0; i < 150; i = i + 1) {
        let p = ro + rd * t;
        let d = map(p);
        if d.x < 0.001 {
            return star_color(d.y, d.z);
        }
        t += d.x * 0.7;
        if t > 50.0 {
            break;
        }
    }
    return vec3f(0.0);
}

@fragment
fn fragment(@location(0) uv: vec2f) -> @location(0) vec4f {
    let ro = vec3f(0.0, slider5.y * 10.0, -slider5.x * 20.0 - 5.0);
    var rd = vec3f(uv, 1.0);
    rd -= 0.5;
    rd *= 2.0;
    rd.y *= -1.0;
    rd.x *= iResolution.x / iResolution.y;
    rd = normalize(rd);
    rd = rot((slider5.z - 0.5) * 10.0, slider5.w * 6.28, 0.0) * rd;
    return vec4f(rm(ro, rd), 1.0);
}
