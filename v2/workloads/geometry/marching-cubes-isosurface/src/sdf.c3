module sdf;

const int NX = 32;
const int NY = 32;
const int NZ = 32;
const int BRICK_SIZE = NX * NY * NZ;

alias Vec4 = float[<4>];

fn Vec4 v4_sqrt(Vec4 v) @inline {
    return {
        $$sqrt(v[0]),
        $$sqrt(v[1]),
        $$sqrt(v[2]),
        $$sqrt(v[3])
    };
}

fn float sin_approx(float x_in) {
    float pi = 3.141592653589793f;
    float two_pi = 6.283185307179586f;
    float x = x_in;
    while (x > pi) x -= two_pi;
    while (x < -pi) x += two_pi;
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 * (1.0f / 5040.0f))));
}

fn float cos_approx(float x_in) {
    return sin_approx(x_in + 1.5707963267948966f);
}

fn Vec4 smin4(Vec4 a, Vec4 b, float k) @inline {
    Vec4 diff = a - b;
    Vec4 adiff = {
        diff[0] < 0.0f ? -diff[0] : diff[0],
        diff[1] < 0.0f ? -diff[1] : diff[1],
        diff[2] < 0.0f ? -diff[2] : diff[2],
        diff[3] < 0.0f ? -diff[3] : diff[3]
    };
    Vec4 hk = { k, k, k, k };
    Vec4 zero4 = { 0.0f, 0.0f, 0.0f, 0.0f };
    Vec4 h = hk - adiff;
    h = {
        h[0] > 0.0f ? h[0] : 0.0f,
        h[1] > 0.0f ? h[1] : 0.0f,
        h[2] > 0.0f ? h[2] : 0.0f,
        h[3] > 0.0f ? h[3] : 0.0f
    };
    Vec4 m = {
        a[0] < b[0] ? a[0] : b[0],
        a[1] < b[1] ? a[1] : b[1],
        a[2] < b[2] ? a[2] : b[2],
        a[3] < b[3] ? a[3] : b[3]
    };
    float inv4k = 0.25f / k;
    return m - h * h * (Vec4){ inv4k, inv4k, inv4k, inv4k };
}

// Evaluates 3 volumetric SDF modes using 4-wide X-lane SIMD:
// mode 0: exact sphere (for Euler characteristic V - E + F = 2 KAT)
// mode 1: torus + spherical core smooth union
// mode 2: 3-metaball smooth union + gyroid ripple
fn void eval_brick(float* brick, int mode) {
    Vec4 x_off = { 0.0f, 1.0f, 2.0f, 3.0f };
    for (int z = 0; z < NZ; z++) {
        float pz = ((float)z - 15.5f) * (2.0f / 15.5f);
        for (int y = 0; y < NY; y++) {
            float py = ((float)y - 15.5f) * (2.0f / 15.5f);
            int row = (z * NY + y) * NX;
            for (int x = 0; x < NX; x += 4) {
                Vec4 vx = ((Vec4){ (float)x, (float)x, (float)x, (float)x } + x_off - (Vec4){ 15.5f, 15.5f, 15.5f, 15.5f }) * (Vec4){ 2.0f / 15.5f, 2.0f / 15.5f, 2.0f / 15.5f, 2.0f / 15.5f };
                Vec4 vy = { py, py, py, py };
                Vec4 vz = { pz, pz, pz, pz };
                Vec4 val;

                if (mode == 0) {
                    Vec4 d2 = vx * vx + vy * vy + vz * vz;
                    val = v4_sqrt(d2) - (Vec4){ 1.25f, 1.25f, 1.25f, 1.25f };
                } else if (mode == 1) {
                    // Pure genus-1 torus in XY (R=0.95, r=0.40) -> Euler characteristic == 0
                    Vec4 qx = v4_sqrt(vx * vx + vy * vy) - (Vec4){ 0.95f, 0.95f, 0.95f, 0.95f };
                    val = v4_sqrt(qx * qx + vz * vz) - (Vec4){ 0.40f, 0.40f, 0.40f, 0.40f };
                } else {
                    // 3 metaballs smooth-unioned
                    Vec4 cx0 = vx - (Vec4){ -0.55f, -0.55f, -0.55f, -0.55f };
                    Vec4 cy0 = vy - (Vec4){ -0.25f, -0.25f, -0.25f, -0.25f };
                    Vec4 d0 = v4_sqrt(cx0 * cx0 + cy0 * cy0 + vz * vz) - (Vec4){ 0.65f, 0.65f, 0.65f, 0.65f };

                    Vec4 cx1 = vx - (Vec4){ 0.55f, 0.55f, 0.55f, 0.55f };
                    Vec4 cy1 = vy - (Vec4){ 0.20f, 0.20f, 0.20f, 0.20f };
                    Vec4 cz1 = vz - (Vec4){ 0.15f, 0.15f, 0.15f, 0.15f };
                    Vec4 d1 = v4_sqrt(cx1 * cx1 + cy1 * cy1 + cz1 * cz1) - (Vec4){ 0.62f, 0.62f, 0.62f, 0.62f };

                    Vec4 cy2 = vy - (Vec4){ 0.52f, 0.52f, 0.52f, 0.52f };
                    Vec4 cz2 = vz - (Vec4){ -0.35f, -0.35f, -0.35f, -0.35f };
                    Vec4 d2 = v4_sqrt(vx * vx + cy2 * cy2 + cz2 * cz2) - (Vec4){ 0.58f, 0.58f, 0.58f, 0.58f };

                    val = smin4(smin4(d0, d1, 0.35f), d2, 0.35f);
                }

                brick[row + x]     = val[0];
                brick[row + x + 1] = val[1];
                brick[row + x + 2] = val[2];
                brick[row + x + 3] = val[3];
            }
        }
    }
}
