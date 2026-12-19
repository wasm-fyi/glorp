#include "tunnel.h"

static inline float minf(float a, float b) { return a < b ? a : b; }
static inline float maxf(float a, float b) { return a > b ? a : b; }
static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline float smin(float a, float b, float k) {
    float h = clampf(0.5f + 0.5f * (b - a) / k, 0.0f, 1.0f);
    return b * (1.0f - h) + a * h - k * h * (1.0f - h);
}

static float sd_round_box(float px, float py, float pz, float bx, float by, float bz, float r) {
    float qx = fabsf(px) - bx;
    float qy = fabsf(py) - by;
    float qz = fabsf(pz) - bz;
    float mx = maxf(qx, 0.0f);
    float my = maxf(qy, 0.0f);
    float mz = maxf(qz, 0.0f);
    return sqrtf(mx * mx + my * my + mz * mz) + minf(maxf(qx, maxf(qy, qz)), 0.0f) - r;
}

static float eval_vehicle_sdf(float x, float y, float z, float fastback_tan, float spoiler_h) {
    // Tunnel world coords: x in [0, 4.0], y in [0, 2.0] (vertical), z in [-1.0, 1.0] (spanwise)
    // Main vehicle chassis centered around x=1.55, y=0.52, z=0.0
    float cx = x - 1.55f;
    float cy = y - 0.50f;
    float cz = z;

    float body = sd_round_box(cx, cy, cz, 0.62f, 0.22f, 0.34f, 0.07f);

    // Aerodynamic nose taper (half-space cut)
    float nose_cut = (x - 0.90f) * (-0.52f) + (y - 0.58f) * 0.85f;
    body = maxf(body, nose_cut);

    // Fastback rear slant plane (angled downward toward rear)
    float rear_cut = (x - 1.72f) * fastback_tan + (y - 0.72f);
    float cos_norm = 1.0f / sqrtf(1.0f + fastback_tan * fastback_tan);
    body = maxf(body, rear_cut * cos_norm);

    // Underbody rear diffuser ramp
    float diff_cut = (x - 1.90f) * 0.25f - (y - 0.26f);
    body = maxf(body, diff_cut * 0.97f);

    // Rear wing spoiler
    float wing = sd_round_box(x - 2.16f, y - (0.64f + spoiler_h), cz, 0.07f, 0.025f, 0.33f, 0.012f);
    float pylon_l = sd_round_box(x - 2.14f, y - 0.56f, cz - 0.18f, 0.03f, 0.09f, 0.015f, 0.005f);
    float pylon_r = sd_round_box(x - 2.14f, y - 0.56f, cz + 0.18f, 0.03f, 0.09f, 0.015f, 0.005f);

    float d = smin(body, wing, 0.02f);
    d = smin(d, pylon_l, 0.01f);
    d = smin(d, pylon_r, 0.01f);

    // Subtract wheel arch wells
    float w_front = sd_round_box(x - 1.16f, y - 0.24f, fabsf(cz) - 0.28f, 0.10f, 0.11f, 0.08f, 0.02f);
    float w_rear  = sd_round_box(x - 1.96f, y - 0.24f, fabsf(cz) - 0.28f, 0.10f, 0.11f, 0.08f, 0.02f);
    d = maxf(d, -minf(w_front, w_rear));

    return d;
}

static inline int cidx(int i, int j, int k) { return (k * NY + j) * NX + i; }

void build_vehicle_sdf(TunnelGrid *g, float fastback_deg, float spoiler_height) {
    memset(g, 0, sizeof(TunnelGrid));
    const float h = 4.0f / (float)NX; // dx = dy = dz = 1/12
    const float fastback_tan = (float)tan((double)fastback_deg * 3.14159265358979323846 / 180.0);

    for (int k = 0; k < NZ; k++) {
        float z = ((float)k + 0.5f) * h - 1.0f;
        for (int j = 0; j < NY; j++) {
            float y = ((float)j + 0.5f) * h;
            for (int i = 0; i < NX; i++) {
                float x = ((float)i + 0.5f) * h;
                int id = cidx(i, j, k);
                float phi = eval_vehicle_sdf(x, y, z, fastback_tan, spoiler_height);
                // Solid floor at y = 0
                phi = minf(phi, y - 0.08f);
                g->phi[id] = phi;

                // Smooth Heaviside cut-cell fluid volume fraction
                float eps = 0.75f * h;
                if (phi >= eps) {
                    g->vol_frac[id] = 1.0f;
                } else if (phi <= -eps) {
                    g->vol_frac[id] = 0.0f;
                } else {
                    float t = (phi + eps) / (2.0f * eps);
                    g->vol_frac[id] = t * t * (3.0f - 2.0f * t);
                }
            }
        }
    }

    // Extract cut-cell surface normals & surface area density on vehicle interface
    const float inv_2h = 1.0f / (2.0f * h);
    for (int k = 1; k < NZ - 1; k++) {
        for (int j = 1; j < NY - 1; j++) {
            for (int i = 1; i < NX - 1; i++) {
                int id = cidx(i, j, k);
                float vf = g->vol_frac[id];
                if (vf > 0.01f && vf < 0.99f && j > 1) {
                    float gx = (g->phi[cidx(i + 1, j, k)] - g->phi[cidx(i - 1, j, k)]) * inv_2h;
                    float gy = (g->phi[cidx(i, j + 1, k)] - g->phi[cidx(i, j - 1, k)]) * inv_2h;
                    float gz = (g->phi[cidx(i, j, k + 1)] - g->phi[cidx(i, j, k - 1)]) * inv_2h;
                    float gn = sqrtf(gx * gx + gy * gy + gz * gz) + 1.0e-8f;
                    // Normal pointing into solid (force direction = +p * n_into_solid)
                    g->surf_nx[id] = -gx / gn;
                    g->surf_ny[id] = -gy / gn;
                    g->surf_nz[id] = -gz / gn;
                    g->surf_area[id] = h * h * (1.0f - fabsf(2.0f * vf - 1.0f));
                }
            }
        }
    }

    // Cut-cell face apertures (harmonic/min fluid openness across adjacent cells)
    for (int k = 0; k < NZ; k++) {
        for (int j = 0; j < NY; j++) {
            for (int i = 0; i <= NX; i++) {
                int ui = (k * NY + j) * (NX + 1) + i;
                float a = (i == 0 || i == NX) ? 1.0f : minf(g->vol_frac[cidx(i - 1, j, k)], g->vol_frac[cidx(i, j, k)]);
                if (j == 0) a = 0.0f;
                g->ax[ui] = a;
            }
        }
    }
    for (int k = 0; k < NZ; k++) {
        for (int j = 0; j <= NY; j++) {
            for (int i = 0; i < NX; i++) {
                int vi = (k * (NY + 1) + j) * NX + i;
                float a = (j == 0 || j == NY) ? 0.0f : minf(g->vol_frac[cidx(i, j - 1, k)], g->vol_frac[cidx(i, j, k)]);
                g->ay[vi] = a;
            }
        }
    }
    for (int k = 0; k <= NZ; k++) {
        for (int j = 0; j < NY; j++) {
            for (int i = 0; i < NX; i++) {
                int wi = (k * NY + j) * NX + i;
                float a = (k == 0 || k == NZ) ? 0.0f : minf(g->vol_frac[cidx(i, j, k - 1)], g->vol_frac[cidx(i, j, k)]);
                if (j == 0) a = 0.0f;
                g->az[wi] = a;
            }
        }
    }
}
