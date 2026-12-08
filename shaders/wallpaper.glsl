//!HOOK MAIN
//!BIND HOOKED
//!BIND SCENE
//!DESC animated wallpaper: drifting clouds, starry space, rippling water

// Painted for wallpapers/landscape.png cropped to 1920x1200. Positions below
// are pixels in that frame. The SCENE texture (red: sky, green: water, blue: starry space) is
// appended to this file by modules/animated-wallpaper.nix.
#define FPS 24.0
#define RES vec2(1920.0, 1200.0)
#define VANISH vec2(1530.0, 790.0)  // where the cloud streaks converge
#define SUN vec2(1577.0, 862.0)

float hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
               mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
    return 0.57 * noise(p) + 0.29 * noise(p * 2.03 + 7.1) + 0.14 * noise(p * 4.01 + 3.7);
}

vec3 image(vec2 px) { return HOOKED_tex(px / RES).rgb; }

float luminance(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

// Clouds stream out of the vanishing point toward the viewer, faster the
// closer they get. Two half-offset copies cross-fade so the loop never jumps.
vec3 clouds(vec2 px, float amount, float t) {
    vec2 billow = vec2(fbm(px / 150.0 + vec2(t * 0.11, 0.0)),
                       fbm(px / 150.0 + vec2(31.0, t * 0.09))) - 0.5;
    vec2 base = px + billow * 16.0 * amount;
    vec2 travel = (px - VANISH) * 0.075 * amount;
    float phase = t / 13.0 + 0.35 * noise(px / 420.0);
    float a = fract(phase);
    float b = fract(phase + 0.5);
    return mix(image(base - travel * (a - 0.5)),
               image(base - travel * (b - 0.5)),
               abs(2.0 * a - 1.0));
}

// How far a pixel stands out from everything around it. High for stars and
// lamps, near zero on lines and edges, which have a bright neighbour.
float isolated(vec2 px) {
    float brightest = 0.0;
    for (int i = 0; i < 12; i++) {
        float r = float(i) * 0.5236;
        brightest = max(brightest, luminance(image(px + 4.0 * vec2(cos(r), sin(r)))));
    }
    return luminance(image(px)) - brightest;
}

// The light a point adds on top of its surroundings. Twinkling scales only this,
// so a dimmed star fades into the sky instead of leaving a dark spot.
vec3 excess(vec2 px) {
    vec3 around = 0.25 * (image(px + vec2(4.0, 0.0)) + image(px - vec2(4.0, 0.0))
                        + image(px + vec2(0.0, 4.0)) + image(px - vec2(0.0, 4.0)));
    return max(image(px) - around, 0.0);
}

// How much of this pixel is open space, which must hold still. Averaged over a
// neighbourhood so that a painted star counts as part of the sky around it.
float openSpace(vec2 px, float painted) {
    vec3 a = vec3(0.0);
    for (int i = 0; i < 8; i++) {
        float r = float(i) * 0.7854;
        a += image(px + 9.0 * vec2(cos(r), sin(r)));
    }
    a /= 8.0;
    float dim = smoothstep(0.50, 0.30, luminance(a));
    float blue = smoothstep(0.09, 0.17, a.b - a.r);
    float cool = smoothstep(0.06, -0.04, a.r - a.b);
    return dim * max(blue, painted * cool);
}

// One layer of stars: at most one per grid cell, each with its own twinkle.
vec3 stars(vec2 px, float cell, float density, float size, float t) {
    vec2 id = floor(px / cell);
    float seed = hash(id);
    if (seed > density) return vec3(0.0);
    vec2 centre = (id + 0.2 + 0.6 * vec2(hash(id + 11.0), hash(id + 23.0))) * cell;
    vec2 d = px - centre;
    float twinkle = 0.5 + 0.5 * sin(t * (1.0 + 2.5 * hash(id + 5.0)) + seed * 400.0);
    twinkle *= twinkle;
    float core = exp(-dot(d, d) / (size * size));
    // The brightest few get a four-pointed glint like the painted ones.
    float glint = step(seed, density * 0.06)
        * (exp(-abs(d.x) / 7.0 - d.y * d.y) + exp(-abs(d.y) / 7.0 - d.x * d.x));
    vec3 tint = mix(vec3(0.65, 0.80, 1.0), vec3(1.0, 0.88, 0.75), hash(id + 41.0));
    return tint * (core + glint * 0.7) * twinkle;
}

// A meteor every few seconds, parallel to the painted streaks.
vec3 meteor(vec2 px, float t, float period, float salt) {
    float n = floor(t / period + salt);
    float age = fract(t / period + salt) * period;
    if (age > 1.3) return vec3(0.0);
    vec2 dir = normalize(vec2(0.83, 0.56));
    vec2 start = vec2(80.0 + 1300.0 * hash(vec2(n, salt)), 30.0 + 380.0 * hash(vec2(salt, n)));
    vec2 head = start + dir * age * 700.0;
    vec2 d = px - head;
    float along = -dot(d, dir);
    float across = dot(d, vec2(-dir.y, dir.x));
    float tail = step(0.0, along) * exp(-along / 170.0) * exp(-across * across / 2.2);
    float glow = exp(-dot(d, d) / 16.0);
    return vec3(0.75, 0.88, 1.0) * (tail + glow) * 1.4 * sin(3.14159 * age / 1.3);
}

vec4 hook() {
    vec2 px = HOOKED_pos * RES;
    float t = mod(float(frame), FPS * 3600.0) / FPS;
    vec3 SCENE_s = texture(SCENE, HOOKED_pos).rgb;
    float sky = SCENE_s.r;
    float water = SCENE_s.g;

    vec3 c = image(px);

    if (sky > 0.01) {
        vec3 still = c;
        float space = openSpace(px, SCENE_s.b) * sky;

        // Calm near the vanishing point so the sun's glow does not smear.
        float amount = sky * (1.0 - space) * smoothstep(40.0, 350.0, length(px - VANISH));
        c = mix(clouds(px, amount, t), still, space);

        // The painted stars twinkle where they are.
        float point = smoothstep(0.02, 0.10, isolated(px)) * space;
        c += excess(px) * point * 0.9 * sin(t * 2.2 + 6.2831 * hash(floor(px / 4.0)));

        // Extra stars, fixed in place.
        c += space * (stars(px, 38.0, 0.30, 1.1, t) * 0.65 + stars(px, 97.0, 0.35, 1.7, t));

        // Nebula light slowly brightens and fades.
        float gas = fbm(px / 210.0 + vec2(t * 0.045, -t * 0.02));
        c += space * smoothstep(0.50, 0.85, gas) * vec3(0.03, 0.09, 0.13);

        float open = smoothstep(0.62, 0.35, luminance(c)) * sky * smoothstep(800.0, 550.0, px.y);
        c += open * (meteor(px, t, 3.7, 0.13) + meteor(px, t, 5.9, 0.61) + meteor(px, t, 9.1, 0.37));
    }

    if (water > 0.01) {
        // Ripples lie parallel to the tilted horizon and shrink with distance.
        float row = px.y + 0.28 * px.x;
        float near = clamp((px.y - 880.0) / 300.0, 0.15, 1.0);
        float swell = sin(row / mix(2.5, 7.0, near) - t * 2.4 + 5.0 * noise(px / vec2(60.0, 25.0)));
        float chop = noise(vec2(px.x / 26.0 - t * 0.7, row / 6.0 + t * 1.3)) - 0.5;
        vec2 shift = vec2(swell * 3.0 + chop * 9.0, chop * 3.0) * near;
        vec3 w = image(px + shift * water);

        // Leave the town and shoreline silhouettes still.
        float wet = water * smoothstep(0.13, 0.24, luminance(c));
        w *= 1.0 + 0.09 * swell * near;

        // Sunlight breaking up on the wave crests.
        float path = exp(-pow((px.x - (SUN.x + (px.y - SUN.y) * 0.36)) / (18.0 + 90.0 * near), 2.0));
        float spark = noise(vec2(px.x / 9.0 + t * 0.9, row / 3.0 - t * 2.0));
        w += vec3(1.0, 0.62, 0.35) * smoothstep(0.68, 0.92, spark) * path * 0.55;
        c = mix(c, w, wet);
    }

    // City lights flicker on the dark land.
    if (sky < 0.5 && water < 0.5 && c.r > 0.35 && c.r - c.b > 0.12) {
        float lamp = smoothstep(0.04, 0.16, isolated(px));
        c += excess(px) * lamp * 0.6 * sin(t * 3.0 + 6.2831 * hash(floor(px / 6.0)));
    }

    // The sun breathes.
    vec2 s = px - SUN;
    c += vec3(1.0, 0.55, 0.25) * exp(-dot(s, s) / 14000.0) * (0.07 + 0.05 * sin(t * 0.7));

    return vec4(c, 1.0);
}

