module cubemap;

import math3d;

extern(C) @nogc nothrow:

enum int FACE_SIZE = 64;
enum int FACE_COUNT = 6;
enum int FACE_TEXELS = FACE_SIZE * FACE_SIZE;

// Standard OpenGL / DirectX cubemap face order:
// 0: +X, 1: -X, 2: +Y, 3: -Y, 4: +Z, 5: -Z
enum : ubyte {
    FACE_PX = 0,
    FACE_NX = 1,
    FACE_PY = 2,
    FACE_NY = 3,
    FACE_PZ = 4,
    FACE_NZ = 5,
}

struct FaceBasis {
    Vec3 normal;
    Vec3 right; // +u direction
    Vec3 up;    // +v direction
}

// Each face basis maps (u, v) in [-1, 1]^2 to unnormalized direction:
// dir = normal + u * right + v * up
__gshared immutable FaceBasis[FACE_COUNT] FACE_BASES = [
    FaceBasis(Vec3( 1.0f,  0.0f,  0.0f), Vec3( 0.0f,  0.0f, -1.0f), Vec3( 0.0f, -1.0f,  0.0f)), // +X
    FaceBasis(Vec3(-1.0f,  0.0f,  0.0f), Vec3( 0.0f,  0.0f,  1.0f), Vec3( 0.0f, -1.0f,  0.0f)), // -X
    FaceBasis(Vec3( 0.0f,  1.0f,  0.0f), Vec3( 1.0f,  0.0f,  0.0f), Vec3( 0.0f,  0.0f,  1.0f)), // +Y
    FaceBasis(Vec3( 0.0f, -1.0f,  0.0f), Vec3( 1.0f,  0.0f,  0.0f), Vec3( 0.0f,  0.0f, -1.0f)), // -Y
    FaceBasis(Vec3( 0.0f,  0.0f,  1.0f), Vec3( 1.0f,  0.0f,  0.0f), Vec3( 0.0f, -1.0f,  0.0f)), // +Z
    FaceBasis(Vec3( 0.0f,  0.0f, -1.0f), Vec3(-1.0f,  0.0f,  0.0f), Vec3( 0.0f, -1.0f,  0.0f)), // -Z
];

// Major-axis LUT indexed by (axis << 1) | signbit(component):
// axis 0=X, 1=Y, 2=Z; signbit 0=pos, 1=neg
__gshared immutable ubyte[6] MAJOR_AXIS_FACE_LUT = [
    FACE_PX, FACE_NX,
    FACE_PY, FACE_NY,
    FACE_PZ, FACE_NZ,
];

struct Cubemap {
    Vec3[FACE_COUNT * FACE_TEXELS] texels;
}

pragma(inline, true)
Vec3 face_uv_to_dir(ubyte face, float u, float v) {
    // u, v in [-1, 1]
    const b = FACE_BASES[face];
    Vec3 d = Vec3(
        b.normal.x + u * b.right.x + v * b.up.x,
        b.normal.y + u * b.right.y + v * b.up.y,
        b.normal.z + u * b.right.z + v * b.up.z
    );
    return v3_norm(d);
}

pragma(inline, true)
void dir_to_face_uv(Vec3 d, out ubyte face, out float u01, out float v01) {
    float ax = fabs_f(d.x);
    float ay = fabs_f(d.y);
    float az = fabs_f(d.z);

    uint axis;
    uint neg;
    float ma;
    float sc;
    float tc;

    if (ax >= ay && ax >= az) {
        axis = 0;
        neg = d.x < 0.0f ? 1 : 0;
        ma = ax;
        sc = neg ? d.z : -d.z;
        tc = -d.y;
    } else if (ay >= az) {
        axis = 1;
        neg = d.y < 0.0f ? 1 : 0;
        ma = ay;
        sc = d.x;
        tc = neg ? -d.z : d.z;
    } else {
        axis = 2;
        neg = d.z < 0.0f ? 1 : 0;
        ma = az;
        sc = neg ? -d.x : d.x;
        tc = -d.y;
    }

    face = MAJOR_AXIS_FACE_LUT[(axis << 1) | neg];
    float inv_ma = ma > 1e-20f ? (0.5f / ma) : 0.0f;
    u01 = clamp_f(sc * inv_ma + 0.5f, 0.0f, 1.0f);
    v01 = clamp_f(tc * inv_ma + 0.5f, 0.0f, 1.0f);
}

// Seamless cubemap texel lookup: when (ix, iy) steps outside [0, FACE_SIZE-1],
// project the extrapolated face-plane vector back onto the cubemap so adjacent
// faces are sampled smoothly across seams and corners without discontinuities.
Vec3 fetch_texel_seamless(const ref Cubemap cm, ubyte face, int ix, int iy) {
    if (ix >= 0 && ix < FACE_SIZE && iy >= 0 && iy < FACE_SIZE) {
        return cm.texels[cast(size_t)face * FACE_TEXELS + cast(size_t)iy * FACE_SIZE + cast(size_t)ix];
    }

    // Map out-of-bounds integer texel center onto the face's tangent plane and fold across edge
    float u = (cast(float)ix + 0.5f) * (2.0f / cast(float)FACE_SIZE) - 1.0f;
    float v = (cast(float)iy + 0.5f) * (2.0f / cast(float)FACE_SIZE) - 1.0f;
    const b = FACE_BASES[face];
    Vec3 d = Vec3(
        b.normal.x + u * b.right.x + v * b.up.x,
        b.normal.y + u * b.right.y + v * b.up.y,
        b.normal.z + u * b.right.z + v * b.up.z
    );

    ubyte nf;
    float nu01, nv01;
    dir_to_face_uv(d, nf, nu01, nv01);
    int nx = floor_to_int(nu01 * cast(float)FACE_SIZE);
    int ny = floor_to_int(nv01 * cast(float)FACE_SIZE);
    if (nx < 0) nx = 0; else if (nx >= FACE_SIZE) nx = FACE_SIZE - 1;
    if (ny < 0) ny = 0; else if (ny >= FACE_SIZE) ny = FACE_SIZE - 1;
    return cm.texels[cast(size_t)nf * FACE_TEXELS + cast(size_t)ny * FACE_SIZE + cast(size_t)nx];
}

Vec3 sample_cubemap_seamless(const ref Cubemap cm, Vec3 dir) {
    ubyte face;
    float u01, v01;
    dir_to_face_uv(dir, face, u01, v01);

    float fx = u01 * cast(float)FACE_SIZE - 0.5f;
    float fy = v01 * cast(float)FACE_SIZE - 0.5f;

    int x0 = floor_to_int(fx);
    int y0 = floor_to_int(fy);
    float tx = fx - cast(float)x0;
    float ty = fy - cast(float)y0;

    Vec3 c00 = fetch_texel_seamless(cm, face, x0,     y0);
    Vec3 c10 = fetch_texel_seamless(cm, face, x0 + 1, y0);
    Vec3 c01 = fetch_texel_seamless(cm, face, x0,     y0 + 1);
    Vec3 c11 = fetch_texel_seamless(cm, face, x0 + 1, y0 + 1);

    Vec3 top = v3_lerp(c00, c10, tx);
    Vec3 bot = v3_lerp(c01, c11, tx);
    return v3_lerp(top, bot, ty);
}

private float hash2_trig(float x, float y) {
    float s = sin_f(x * 12.9898f + y * 78.233f) * 437.585453f;
    return s - cast(float)floor_to_int(s);
}

private float value_noise_2d(float x, float y) {
    int ix = floor_to_int(x);
    int iy = floor_to_int(y);
    float fx = x - cast(float)ix;
    float fy = y - cast(float)iy;
    float ux = fx * fx * (3.0f - 2.0f * fx);
    float uy = fy * fy * (3.0f - 2.0f * fy);
    float a = hash2_trig(cast(float)ix,     cast(float)iy);
    float b = hash2_trig(cast(float)ix + 1, cast(float)iy);
    float c = hash2_trig(cast(float)ix,     cast(float)iy + 1);
    float d = hash2_trig(cast(float)ix + 1, cast(float)iy + 1);
    return lerpf(lerpf(a, b, ux), lerpf(c, d, ux), uy);
}

private float fbm3(float x, float y) {
    float sum = 0.0f;
    float amp = 0.5f;
    for (int i = 0; i < 3; i++) {
        sum += amp * value_noise_2d(x, y);
        x *= 2.03f;
        y *= 2.03f;
        amp *= 0.5f;
    }
    return sum;
}

Vec3 eval_procedural_sky(Vec3 dir, Vec3 sun_dir) {
    float y = dir.y;
    float mu = clamp_f(v3_dot(dir, sun_dir), -1.0f, 1.0f);

    if (y >= 0.0f) {
        // Rayleigh sky gradient from warm horizon to deep zenith blue
        float t_zen = pow_f(clamp_f(y, 0.0f, 1.0f), 0.45f);
        Vec3 horizon = Vec3(0.74f, 0.84f, 0.96f);
        Vec3 zenith  = Vec3(0.11f, 0.28f, 0.68f);
        Vec3 sky = v3_lerp(horizon, zenith, t_zen);

        // Mie forward scattering aureole + crisp solar disc
        float mie = pow_f(clamp_f(mu, 0.0f, 1.0f), 12.0f) * 0.65f;
        float sun_disc = mu > 0.9975f ? 14.0f : (mu > 0.992f ? (mu - 0.992f) * 2500.0f : 0.0f);
        Vec3 sun_col = Vec3(1.0f, 0.92f, 0.76f);
        sky = v3_add(sky, v3_scale(sun_col, mie + sun_disc));

        // Procedural upper-hemisphere cloud wisps via spherical projection
        float inv_y = 1.0f / (y + 0.18f);
        float cloud_u = dir.x * inv_y * 1.4f;
        float cloud_v = dir.z * inv_y * 1.4f;
        float n = fbm3(cloud_u + 3.1f, cloud_v - 1.7f);
        float cloud = clamp_f((n - 0.52f) * 2.8f, 0.0f, 1.0f) * clamp_f(y * 4.0f, 0.0f, 1.0f);
        Vec3 cloud_col = v3_lerp(Vec3(0.88f, 0.90f, 0.94f), Vec3(1.15f, 1.02f, 0.88f), clamp_f(mu * 0.5f + 0.5f, 0.0f, 1.0f));
        sky = v3_lerp(sky, cloud_col, cloud * 0.55f);

        // Distant mountain silhouette near horizon
        float az = atan2_f(dir.z, dir.x);
        float ridge = 0.045f + 0.040f * sin_f(az * 3.0f + 0.7f) + 0.022f * cos_f(az * 7.0f - 1.2f);
        if (y < ridge) {
            float m_fade = clamp_f(y / (ridge + 1e-5f), 0.0f, 1.0f);
            Vec3 mtn = v3_lerp(Vec3(0.10f, 0.13f, 0.18f), Vec3(0.24f, 0.28f, 0.36f), m_fade);
            sky = mtn;
        }
        return sky;
    } else {
        // Warm terrain / ground bounce lower hemisphere
        float t_gnd = pow_f(clamp_f(-y, 0.0f, 1.0f), 0.55f);
        Vec3 g_hor = Vec3(0.32f, 0.30f, 0.28f);
        Vec3 g_nad = Vec3(0.12f, 0.10f, 0.08f);
        Vec3 gnd = v3_lerp(g_hor, g_nad, t_gnd);
        float sun_bounce = 0.12f * clamp_f(mu * 0.5f + 0.5f, 0.0f, 1.0f);
        return v3_add(gnd, Vec3(sun_bounce, sun_bounce * 0.85f, sun_bounce * 0.65f));
    }
}

void generate_skybox(ref Cubemap cm, Vec3 sun_dir) {
    Vec3 sun = v3_norm(sun_dir);
    for (int f = 0; f < FACE_COUNT; f++) {
        for (int iy = 0; iy < FACE_SIZE; iy++) {
            float v = (cast(float)iy + 0.5f) * (2.0f / cast(float)FACE_SIZE) - 1.0f;
            for (int ix = 0; ix < FACE_SIZE; ix++) {
                float u = (cast(float)ix + 0.5f) * (2.0f / cast(float)FACE_SIZE) - 1.0f;
                Vec3 dir = face_uv_to_dir(cast(ubyte)f, u, v);
                cm.texels[cast(size_t)f * FACE_TEXELS + cast(size_t)iy * FACE_SIZE + cast(size_t)ix] =
                    eval_procedural_sky(dir, sun);
            }
        }
    }
}

void fill_constant_cubemap(ref Cubemap cm, Vec3 color) {
    for (size_t i = 0; i < FACE_COUNT * FACE_TEXELS; i++) {
        cm.texels[i] = color;
    }
}
