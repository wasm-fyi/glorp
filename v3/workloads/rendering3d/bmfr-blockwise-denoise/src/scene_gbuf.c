#include "bmfr.h"
#include <string.h>

typedef struct { float x, y, z; } F3;

static inline F3 f3_add(F3 a, F3 b) { return (F3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline F3 f3_sub(F3 a, F3 b) { return (F3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline F3 f3_scale(F3 a, float s) { return (F3){a.x * s, a.y * s, a.z * s}; }
static inline float f3_dot(F3 a, F3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline F3 f3_normed(F3 a) {
    float n = sqrtf(f3_dot(a, a));
    return (n > 1e-6f) ? f3_scale(a, 1.0f / n) : (F3){0.0f, 1.0f, 0.0f};
}

static inline float rand01(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 40;
    return (float)u * (1.0f / 16777216.0f);
}

/* Ray-sphere intersection returning t > 0 or -1 */
static float hit_sphere(F3 ro, F3 rd, F3 c, float r) {
    F3 oc = f3_sub(ro, c);
    float b = f3_dot(oc, rd);
    float cval = f3_dot(oc, oc) - r * r;
    float disc = b * b - cval;
    if (disc < 0.0f) return -1.0f;
    float sq = sqrtf(disc);
    float t1 = -b - sq;
    if (t1 > 0.002f) return t1;
    float t2 = -b + sq;
    return (t2 > 0.002f) ? t2 : -1.0f;
}

BmfrFrame *generate_cornell_gbuffer(int width, int height, uint64_t seed) {
    size_t n = (size_t)width * (size_t)height;
    BmfrFrame *f = (BmfrFrame *)glorp_calloc(1, sizeof(BmfrFrame));
    f->width = width;
    f->height = height;
    f->pos_x = (float *)glorp_malloc(n * sizeof(float));
    f->pos_y = (float *)glorp_malloc(n * sizeof(float));
    f->pos_z = (float *)glorp_malloc(n * sizeof(float));
    f->nrm_x = (float *)glorp_malloc(n * sizeof(float));
    f->nrm_y = (float *)glorp_malloc(n * sizeof(float));
    f->nrm_z = (float *)glorp_malloc(n * sizeof(float));
    f->albedo_r = (float *)glorp_malloc(n * sizeof(float));
    f->albedo_g = (float *)glorp_malloc(n * sizeof(float));
    f->albedo_b = (float *)glorp_malloc(n * sizeof(float));
    f->noisy_r = (float *)glorp_malloc(n * sizeof(float));
    f->noisy_g = (float *)glorp_malloc(n * sizeof(float));
    f->noisy_b = (float *)glorp_malloc(n * sizeof(float));
    f->ref_r = (float *)glorp_malloc(n * sizeof(float));
    f->ref_g = (float *)glorp_malloc(n * sizeof(float));
    f->ref_b = (float *)glorp_malloc(n * sizeof(float));
    f->out_r = (float *)glorp_calloc(n, sizeof(float));
    f->out_g = (float *)glorp_calloc(n, sizeof(float));
    f->out_b = (float *)glorp_calloc(n, sizeof(float));
    f->accum_r = (float *)glorp_calloc(n, sizeof(float));
    f->accum_g = (float *)glorp_calloc(n, sizeof(float));
    f->accum_b = (float *)glorp_calloc(n, sizeof(float));
    f->accum_w = (float *)glorp_calloc(n, sizeof(float));

    uint64_t rng = seed;
    F3 cam = {0.0f, 1.0f, -3.1f};
    F3 sph1_c = {-0.52f, 0.55f, 0.25f};
    float sph1_r = 0.55f;
    F3 sph2_c = {0.58f, 0.42f, -0.15f};
    float sph2_r = 0.42f;
    F3 light_c = {0.0f, 1.96f, 0.1f};

    float aspect = (float)width / (float)height;
    for (int py = 0; py < height; py++) {
        float ndc_y = (1.0f - 2.0f * ((float)py + 0.5f) / (float)height) * 0.58f;
        for (int px = 0; px < width; px++) {
            float ndc_x = (2.0f * ((float)px + 0.5f) / (float)width - 1.0f) * aspect * 0.58f;
            F3 rd = f3_normed((F3){ndc_x, ndc_y, 1.0f});

            float best_t = 1e20f;
            F3 hit_p = {0.0f, 0.0f, 0.0f};
            F3 hit_n = {0.0f, 1.0f, 0.0f};
            F3 alb = {0.75f, 0.75f, 0.75f};

            /* Cornell box planes: x = +-1.25, y = 0..2.0, z = +1.35 */
            if (rd.y < -1e-5f) {
                float t = (0.0f - cam.y) / rd.y;
                if (t > 0.001f && t < best_t) {
                    F3 p = f3_add(cam, f3_scale(rd, t));
                    if (fabsf(p.x) <= 1.25f && p.z >= -1.2f && p.z <= 1.35f) {
                        best_t = t; hit_p = p; hit_n = (F3){0, 1, 0};
                        int chk = ((int)floorf((p.x + 2.0f) * 3.0f) + (int)floorf((p.z + 2.0f) * 3.0f)) & 1;
                        alb = chk ? (F3){0.78f, 0.76f, 0.72f} : (F3){0.42f, 0.44f, 0.48f};
                    }
                }
            }
            if (rd.y > 1e-5f) {
                float t = (2.0f - cam.y) / rd.y;
                if (t > 0.001f && t < best_t) {
                    F3 p = f3_add(cam, f3_scale(rd, t));
                    if (fabsf(p.x) <= 1.25f && p.z >= -1.2f && p.z <= 1.35f) {
                        best_t = t; hit_p = p; hit_n = (F3){0, -1, 0};
                        alb = (F3){0.76f, 0.76f, 0.76f};
                    }
                }
            }
            if (rd.x < -1e-5f) {
                float t = (-1.25f - cam.x) / rd.x;
                if (t > 0.001f && t < best_t) {
                    F3 p = f3_add(cam, f3_scale(rd, t));
                    if (p.y >= 0.0f && p.y <= 2.0f && p.z >= -1.2f && p.z <= 1.35f) {
                        best_t = t; hit_p = p; hit_n = (F3){1, 0, 0};
                        alb = (F3){0.78f, 0.22f, 0.18f};
                    }
                }
            }
            if (rd.x > 1e-5f) {
                float t = (1.25f - cam.x) / rd.x;
                if (t > 0.001f && t < best_t) {
                    F3 p = f3_add(cam, f3_scale(rd, t));
                    if (p.y >= 0.0f && p.y <= 2.0f && p.z >= -1.2f && p.z <= 1.35f) {
                        best_t = t; hit_p = p; hit_n = (F3){-1, 0, 0};
                        alb = (F3){0.18f, 0.72f, 0.24f};
                    }
                }
            }
            if (rd.z > 1e-5f) {
                float t = (1.35f - cam.z) / rd.z;
                if (t > 0.001f && t < best_t) {
                    F3 p = f3_add(cam, f3_scale(rd, t));
                    if (fabsf(p.x) <= 1.25f && p.y >= 0.0f && p.y <= 2.0f) {
                        best_t = t; hit_p = p; hit_n = (F3){0, 0, -1};
                        alb = (F3){0.72f, 0.73f, 0.76f};
                    }
                }
            }

            float ts1 = hit_sphere(cam, rd, sph1_c, sph1_r);
            if (ts1 > 0.0f && ts1 < best_t) {
                best_t = ts1;
                hit_p = f3_add(cam, f3_scale(rd, ts1));
                hit_n = f3_normed(f3_sub(hit_p, sph1_c));
                alb = (F3){0.85f, 0.65f, 0.30f};
            }
            float ts2 = hit_sphere(cam, rd, sph2_c, sph2_r);
            if (ts2 > 0.0f && ts2 < best_t) {
                best_t = ts2;
                hit_p = f3_add(cam, f3_scale(rd, ts2));
                hit_n = f3_normed(f3_sub(hit_p, sph2_c));
                alb = (F3){0.35f, 0.68f, 0.88f};
            }

            /* Clean irradiance = direct area light + color-bleeding indirect GI */
            F3 to_l = f3_sub(light_c, hit_p);
            float dist_l = sqrtf(f3_dot(to_l, to_l));
            F3 ldir = f3_scale(to_l, 1.0f / (dist_l + 1e-6f));
            float ndotl = f3_dot(hit_n, ldir);
            if (ndotl < 0.0f) ndotl = 0.0f;

            /* Soft shadow visibility check against both spheres */
            float sh1 = hit_sphere(hit_p, ldir, sph1_c, sph1_r);
            float sh2 = hit_sphere(hit_p, ldir, sph2_c, sph2_r);
            float vis = ((sh1 > 0.0f && sh1 < dist_l) || (sh2 > 0.0f && sh2 < dist_l)) ? 0.08f : 1.0f;

            float direct = vis * ndotl * 2.2f / (1.0f + 0.35f * dist_l * dist_l);
            float gi_red = 0.14f * (1.25f - hit_p.x) * 0.5f * (0.6f + 0.4f * hit_n.y);
            float gi_grn = 0.14f * (1.25f + hit_p.x) * 0.5f * (0.6f + 0.4f * hit_n.y);
            float gi_amb = 0.16f * (0.5f + 0.5f * hit_n.y);

            F3 ref_irr = {
                direct * 1.05f + gi_red + gi_amb,
                direct * 0.96f + gi_grn + gi_amb,
                direct * 0.86f + gi_amb * 1.1f
            };

            /* Inject realistic zero-mean 1-SPP Monte Carlo noise proportional to irradiance + penumbra */
            float sigma = 0.18f + 0.28f * ref_irr.x + (vis < 0.5f ? 0.16f : 0.0f);
            float n0 = (rand01(&rng) + rand01(&rng) - 1.0f) * sigma;
            float n1 = (rand01(&rng) + rand01(&rng) - 1.0f) * sigma;
            float n2 = (rand01(&rng) + rand01(&rng) - 1.0f) * sigma;

            size_t idx = (size_t)py * (size_t)width + (size_t)px;
            f->pos_x[idx] = hit_p.x; f->pos_y[idx] = hit_p.y; f->pos_z[idx] = hit_p.z;
            f->nrm_x[idx] = hit_n.x; f->nrm_y[idx] = hit_n.y; f->nrm_z[idx] = hit_n.z;
            f->albedo_r[idx] = alb.x; f->albedo_g[idx] = alb.y; f->albedo_b[idx] = alb.z;
            f->ref_r[idx] = ref_irr.x; f->ref_g[idx] = ref_irr.y; f->ref_b[idx] = ref_irr.z;
            f->noisy_r[idx] = (ref_irr.x + n0 > 0.0f) ? (ref_irr.x + n0) : 0.0f;
            f->noisy_g[idx] = (ref_irr.y + n1 > 0.0f) ? (ref_irr.y + n1) : 0.0f;
            f->noisy_b[idx] = (ref_irr.z + n2 > 0.0f) ? (ref_irr.z + n2) : 0.0f;
        }
    }
    return f;
}
