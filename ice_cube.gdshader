shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Surface
uniform vec4 ice_color : source_color = vec4(0.85, 0.95, 1.0, 0.92);
uniform float roughness : hint_range(0.0, 1.0) = 0.15;
uniform float specular : hint_range(0.0, 1.0) = 0.6;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;

// Refraction
uniform float refraction_strength : hint_range(0.0, 0.5) = 0.05;
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;

// Sub-surface detail (internal cracks/bubbles)
uniform float crack_scale : hint_range(1.0, 40.0) = 12.0;
uniform float crack_intensity : hint_range(0.0, 1.0) = 0.45;
uniform float bubble_scale : hint_range(1.0, 60.0) = 28.0;
uniform float bubble_intensity : hint_range(0.0, 1.0) = 0.3;

// Fresnel
uniform float fresnel_power : hint_range(0.5, 8.0) = 3.0;
uniform float fresnel_opacity_min : hint_range(0.0, 1.0) = 0.4;

// Object-space position, so the internal detail moves with the cube.
varying vec3 obj_pos;

void vertex() {
    obj_pos = VERTEX;
}

// --- Noise helpers ---
vec3 hash3(vec3 p) {
    p = vec3(dot(p, vec3(127.1, 311.7, 74.7)),
             dot(p, vec3(269.5, 183.3, 246.1)),
             dot(p, vec3(113.5, 271.9, 124.6)));
    return -1.0 + 2.0 * fract(sin(p) * 43758.5453123);
}

float noise3d(vec3 p) {
    vec3 i = floor(p);
    vec3 f = fract(p);
    vec3 u = f * f * (3.0 - 2.0 * f);

    return mix(mix(mix(dot(hash3(i + vec3(0,0,0)), f - vec3(0,0,0)),
                       dot(hash3(i + vec3(1,0,0)), f - vec3(1,0,0)), u.x),
                   mix(dot(hash3(i + vec3(0,1,0)), f - vec3(0,1,0)),
                       dot(hash3(i + vec3(1,1,0)), f - vec3(1,1,0)), u.x), u.y),
               mix(mix(dot(hash3(i + vec3(0,0,1)), f - vec3(0,0,1)),
                       dot(hash3(i + vec3(1,0,1)), f - vec3(1,0,1)), u.x),
                   mix(dot(hash3(i + vec3(0,1,1)), f - vec3(0,1,1)),
                       dot(hash3(i + vec3(1,1,1)), f - vec3(1,1,1)), u.x), u.y), u.z);
}

float fbm(vec3 p, int octaves) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < octaves; i++) {
        v += a * noise3d(p);
        p *= 2.0;
        a *= 0.5;
    }
    return v;
}

// Voronoi for bubble-like pockets
float voronoi(vec3 p) {
    vec3 i = floor(p);
    vec3 f = fract(p);
    float d = 1.0;
    for (int x = -1; x <= 1; x++)
    for (int y = -1; y <= 1; y++)
    for (int z = -1; z <= 1; z++) {
        vec3 neighbor = vec3(float(x), float(y), float(z));
        vec3 point = hash3(i + neighbor) * 0.5 + 0.5;
        d = min(d, length(neighbor + point - f));
    }
    return d;
}

void fragment() {
    // Internal cracks (FBM noise)
    float cracks = fbm(obj_pos * crack_scale, 4);
    cracks = smoothstep(0.0, 0.35, abs(cracks)) * crack_intensity;

    // Air bubbles (Voronoi)
    float bubbles = voronoi(obj_pos * bubble_scale);
    bubbles = (1.0 - smoothstep(0.0, 0.12, bubbles)) * bubble_intensity;

    float detail = cracks + bubbles;

    // Fresnel-driven opacity
    float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), fresnel_power);
    float alpha = mix(fresnel_opacity_min, 1.0, fresnel);
    alpha = mix(alpha, 1.0, detail * 0.5);

    // Refraction via screen texture
    vec2 ref_offset = NORMAL.xy * refraction_strength;
    vec3 refracted = textureLod(screen_texture, SCREEN_UV + ref_offset, 1.0).rgb;

    // Final color: blend ice tint over refracted background, add white detail
    vec3 col = mix(refracted, ice_color.rgb, alpha * ice_color.a);
    col += vec3(detail * 0.6);

    ALBEDO = col;
    ROUGHNESS = roughness + detail * 0.2;
    SPECULAR = specular;
    METALLIC = metallic;
    ALPHA = mix(ice_color.a, 1.0, fresnel * 0.5);

    // Subtle normal perturbation from cracks
    float eps = 0.01;
    float nx = fbm((obj_pos + vec3(eps,0,0)) * crack_scale, 3) - fbm((obj_pos - vec3(eps,0,0)) * crack_scale, 3);
    float nz = fbm((obj_pos + vec3(0,0,eps)) * crack_scale, 3) - fbm((obj_pos - vec3(0,0,eps)) * crack_scale, 3);
    NORMAL_MAP = normalize(vec3(nx, 1.0, nz)) * 0.5 + 0.5;
    NORMAL_MAP_DEPTH = 0.3;
}