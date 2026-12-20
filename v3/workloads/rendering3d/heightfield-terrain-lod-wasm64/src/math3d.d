module math3d;

@nogc nothrow:

enum float PI_F = 3.14159265358979323846f;
enum float TWO_PI_F = 6.28318530717958647692f;
enum float HALF_PI_F = 1.57079632679489661923f;

float d_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

float d_minf(float a, float b) {
    return a < b ? a : b;
}

float d_maxf(float a, float b) {
    return a > b ? a : b;
}

float d_clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

float d_lerpf(float a, float b, float t) {
    return a + (b - a) * t;
}

float d_smoothstep(float edge0, float edge1, float x) {
    float t = d_clampf((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

int d_floori(float x) {
    int i = cast(int)x;
    return (x < cast(float)i) ? (i - 1) : i;
}

float d_floorf(float x) {
    return cast(float)d_floori(x);
}

float d_sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

private float reduce_pi(float x) {
    int k = cast(int)(x / TWO_PI_F);
    x -= cast(float)k * TWO_PI_F;
    while (x > PI_F) x -= TWO_PI_F;
    while (x < -PI_F) x += TWO_PI_F;
    return x;
}

float d_sinf(float x) {
    x = reduce_pi(x);
    if (x > HALF_PI_F) x = PI_F - x;
    else if (x < -HALF_PI_F) x = -PI_F - x;
    double xd = cast(double)x;
    double x2 = xd * xd;
    double term = xd;
    double sum = xd;
    for (int k = 1; k <= 7; k++) {
        term *= -x2 / cast(double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return cast(float)sum;
}

float d_cosf(float x) {
    return d_sinf(x + HALF_PI_F);
}

float d_tanf(float x) {
    float c = d_cosf(x);
    if (d_fabsf(c) < 1e-6f) c = (c < 0.0f) ? -1e-6f : 1e-6f;
    return d_sinf(x) / c;
}

float d_expf(float x) {
    if (x > 20.0f) x = 20.0f;
    if (x < -20.0f) return 0.0f;
    enum double LN2 = 0.69314718055994530942;
    int k = cast(int)(cast(double)x / LN2 + (x >= 0.0f ? 0.5 : -0.5));
    double r = cast(double)x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 11; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    if (k >= 0) {
        for (int i = 0; i < k; i++) sum *= 2.0;
    } else {
        for (int i = 0; i < -k; i++) sum *= 0.5;
    }
    return cast(float)sum;
}

float d_atanf(float z) {
    float az = d_fabsf(z);
    bool inv = az > 1.0f;
    if (inv) az = 1.0f / az;
    // Remez-like minimax approximation on [0, 1]
    float z2 = az * az;
    float r = az * (0.9998660f + z2 * (-0.3302995f + z2 * (0.1801410f + z2 * (-0.0851330f + z2 * 0.0208351f))));
    if (inv) r = HALF_PI_F - r;
    return (z < 0.0f) ? -r : r;
}

float d_atan2f(float y, float x) {
    if (x > 0.0f) return d_atanf(y / x);
    if (x < 0.0f) return (y >= 0.0f) ? (d_atanf(y / x) + PI_F) : (d_atanf(y / x) - PI_F);
    if (y > 0.0f) return HALF_PI_F;
    if (y < 0.0f) return -HALF_PI_F;
    return 0.0f;
}

float d_powf_pos(float base, float exp) {
    if (base <= 0.0f) return 0.0f;
    // Integer/fractional power via repeated squaring + exp(log)
    if (exp == 0.0f) return 1.0f;
    // Fast path for positive exponent via log approximation
    double x = cast(double)base;
    int p2 = 0;
    while (x >= 2.0) { x *= 0.5; p2++; }
    while (x < 1.0) { x *= 2.0; p2--; }
    double u = (x - 1.0) / (x + 1.0);
    double u2 = u * u;
    double ln_x = 2.0 * u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 / 9.0))));
    ln_x += cast(double)p2 * 0.69314718055994530942;
    return d_expf(cast(float)(ln_x * cast(double)exp));
}

struct Vec3 {
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
}

Vec3 v3(float x, float y, float z) {
    Vec3 r;
    r.x = x;
    r.y = y;
    r.z = z;
    return r;
}

Vec3 v3_add(Vec3 a, Vec3 b) { return v3(a.x + b.x, a.y + b.y, a.z + b.z); }
Vec3 v3_sub(Vec3 a, Vec3 b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
Vec3 v3_scale(Vec3 a, float s) { return v3(a.x * s, a.y * s, a.z * s); }

float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

float v3_len(Vec3 a) {
    return d_sqrtf(v3_dot(a, a));
}

Vec3 v3_norm(Vec3 a) {
    float l = v3_len(a);
    if (l < 1e-8f) return v3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / l;
    return v3(a.x * inv, a.y * inv, a.z * inv);
}

struct Vec4 {
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    float w = 0.0f;
}

struct Mat4 {
    float[16] m; // column-major: m[col*4 + row]
}

Mat4 mat4_mul(const ref Mat4 a, const ref Mat4 b) {
    Mat4 r;
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            float sum = 0.0f;
            for (int k = 0; k < 4; k++) {
                sum += a.m[k * 4 + row] * b.m[col * 4 + k];
            }
            r.m[col * 4 + row] = sum;
        }
    }
    return r;
}

Vec4 mat4_mul_v4(const ref Mat4 a, Vec3 p, float w) {
    Vec4 r;
    r.x = a.m[0] * p.x + a.m[4] * p.y + a.m[8] * p.z + a.m[12] * w;
    r.y = a.m[1] * p.x + a.m[5] * p.y + a.m[9] * p.z + a.m[13] * w;
    r.z = a.m[2] * p.x + a.m[6] * p.y + a.m[10] * p.z + a.m[14] * w;
    r.w = a.m[3] * p.x + a.m[7] * p.y + a.m[11] * p.z + a.m[15] * w;
    return r;
}

Mat4 mat4_perspective(float fovy_rad, float aspect, float znear, float zfar) {
    Mat4 r;
    for (int i = 0; i < 16; i++) r.m[i] = 0.0f;
    float f = 1.0f / d_tanf(fovy_rad * 0.5f);
    r.m[0] = f / aspect;
    r.m[5] = f;
    r.m[10] = (zfar + znear) / (znear - zfar);
    r.m[11] = -1.0f;
    r.m[14] = (2.0f * zfar * znear) / (znear - zfar);
    return r;
}

Mat4 mat4_look_at(Vec3 eye, Vec3 center, Vec3 up) {
    Vec3 f = v3_norm(v3_sub(center, eye));
    Vec3 s = v3_norm(v3_cross(f, up));
    Vec3 u = v3_cross(s, f);
    Mat4 r;
    r.m[0] = s.x;  r.m[4] = s.y;  r.m[8] = s.z;   r.m[12] = -v3_dot(s, eye);
    r.m[1] = u.x;  r.m[5] = u.y;  r.m[9] = u.z;   r.m[13] = -v3_dot(u, eye);
    r.m[2] = -f.x; r.m[6] = -f.y; r.m[10] = -f.z; r.m[14] = v3_dot(f, eye);
    r.m[3] = 0.0f; r.m[7] = 0.0f; r.m[11] = 0.0f; r.m[15] = 1.0f;
    return r;
}

struct Frustum {
    Vec4[6] planes; // normalized (ax + by + cz + d >= 0 inside)
}

Frustum extract_frustum(const ref Mat4 vp) {
    Frustum fr;
    // Rows of column-major VP
    float[4] r0 = [vp.m[0], vp.m[4], vp.m[8], vp.m[12]];
    float[4] r1 = [vp.m[1], vp.m[5], vp.m[9], vp.m[13]];
    float[4] r2 = [vp.m[2], vp.m[6], vp.m[10], vp.m[14]];
    float[4] r3 = [vp.m[3], vp.m[7], vp.m[11], vp.m[15]];

    float[4][6] raw;
    for (int i = 0; i < 4; i++) {
        raw[0][i] = r3[i] + r0[i]; // Left
        raw[1][i] = r3[i] - r0[i]; // Right
        raw[2][i] = r3[i] + r1[i]; // Bottom
        raw[3][i] = r3[i] - r1[i]; // Top
        raw[4][i] = r3[i] + r2[i]; // Near
        raw[5][i] = r3[i] - r2[i]; // Far
    }
    for (int p = 0; p < 6; p++) {
        float l = d_sqrtf(raw[p][0] * raw[p][0] + raw[p][1] * raw[p][1] + raw[p][2] * raw[p][2]);
        float inv = l > 1e-8f ? 1.0f / l : 1.0f;
        fr.planes[p].x = raw[p][0] * inv;
        fr.planes[p].y = raw[p][1] * inv;
        fr.planes[p].z = raw[p][2] * inv;
        fr.planes[p].w = raw[p][3] * inv;
    }
    return fr;
}

bool frustum_aabb_visible(const ref Frustum fr, Vec3 bmin, Vec3 bmax) {
    for (int p = 0; p < 6; p++) {
        Vec4 pl = fr.planes[p];
        float px = pl.x >= 0.0f ? bmax.x : bmin.x;
        float py = pl.y >= 0.0f ? bmax.y : bmin.y;
        float pz = pl.z >= 0.0f ? bmax.z : bmin.z;
        if (pl.x * px + pl.y * py + pl.z * pz + pl.w < 0.0f) {
            return false;
        }
    }
    return true;
}
