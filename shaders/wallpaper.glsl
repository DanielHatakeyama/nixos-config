//!HOOK MAIN
//!BIND HOOKED
//!DESC animated wallpaper: drifting sky, rippling water, twinkling stars

// Tuned to wallpapers/landscape.png. Coordinates are 0..1, origin top left.
#define FPS 24.0

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
               mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

vec4 hook() {
    vec2 uv = HOOKED_pos;
    float t = float(frame) / FPS;

    // The horizon is tilted, rising from left to right.
    float horizon = 0.90 - 0.32 * uv.x;
    float sky = smoothstep(0.02, -0.12, uv.y - horizon);

    // Clouds billow: slow noise displacement, faded out near the ground.
    vec2 q = uv * vec2(7.0, 5.0);
    vec2 drift = vec2(noise(q + vec2(t * 0.22, t * 0.09)),
                      noise(q + vec2(19.0 - t * 0.17, t * 0.13))) - 0.5;
    vec2 p = uv + drift * 0.012 * sky;

    // Water ripples in the lower right.
    float water = smoothstep(0.60, 0.72, uv.x) * smoothstep(0.82, 0.90, uv.y);
    p.x += sin(uv.y * 420.0 - t * 2.6) * 0.0016 * water;
    p.y += sin(uv.x * 90.0 + t * 1.7) * 0.0012 * water;

    vec4 c = HOOKED_tex(p);
    float luma = dot(c.rgb, vec3(0.299, 0.587, 0.114));

    // Stars: small bright points against the darker blue sky.
    vec2 d = HOOKED_pt * 3.0;
    float around = dot(HOOKED_tex(p + vec2(d.x, 0.0)).rgb + HOOKED_tex(p - vec2(d.x, 0.0)).rgb
                     + HOOKED_tex(p + vec2(0.0, d.y)).rgb + HOOKED_tex(p - vec2(0.0, d.y)).rgb,
                       vec3(0.25 / 3.0));
    float star = smoothstep(0.04, 0.16, luma - around) * smoothstep(0.40, 0.20, around) * sky;
    float phase = hash(floor(uv / (HOOKED_pt * 4.0))) * 6.2831;
    c.rgb *= 1.0 + star * 0.9 * sin(t * 2.2 + phase);

    // The sun breathes.
    vec2 s = (uv - vec2(0.795, 0.72)) * vec2(1.6, 1.0);
    c.rgb += vec3(1.0, 0.55, 0.25) * exp(-dot(s, s) * 45.0) * (0.06 + 0.06 * sin(t * 0.8));

    return c;
}
