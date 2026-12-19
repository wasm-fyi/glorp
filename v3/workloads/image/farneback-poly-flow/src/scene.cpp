#include "farneback.hpp"
#include <math.h>
#include <stdlib.h>

static float texture_signal(float x, float y, uint32_t seed) {
    float p = (float)seed * 0.7f;
    float s1 = sinf(x * 0.28f + p) * cosf(y * 0.24f - p * 0.5f);
    float s2 = sinf((x + y) * 0.45f) * 0.6f + cosf((x - y) * 0.52f) * 0.5f;
    float s3 = sinf(x * 0.91f + 0.3f * sinf(y * 0.2f)) * 0.35f;
    float base = 120.0f + 58.0f * s1 + 36.0f * s2 + 22.0f * s3;
    if (base < 0.0f) base = 0.0f;
    if (base > 255.0f) base = 255.0f;
    return base;
}

static void true_motion(float x, float y, int w, int h, uint32_t scene_id, float &u, float &v) {
    float cx = (float)w * 0.5f;
    float cy = (float)h * 0.5f;
    float dx = x - cx;
    float dy = y - cy;
    float r2 = dx * dx + dy * dy;

    if (scene_id == 0) {
        /* Smooth vortex + translating foreground patch */
        float swirl = expf(-r2 / 1800.0f);
        u = 1.6f + swirl * (-0.085f * dy);
        v = -0.9f + swirl * (0.085f * dx);
    } else {
        /* Radial zoom + horizontal shear */
        float env = expf(-r2 / 2600.0f);
        u = 0.045f * dx * env + 1.2f * sinf(y * 0.05f);
        v = 0.045f * dy * env - 0.8f * cosf(x * 0.04f);
    }
}

ScenePair generate_flow_scene(int w, int h, uint32_t scene_id) {
    ScenePair sp;
    sp.img1 = alloc_image(w, h);
    sp.img2 = alloc_image(w, h);
    sp.gt = alloc_flow(w, h);

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t idx = (size_t)y * (size_t)w + (size_t)x;
            float u = 0.0f, v = 0.0f;
            true_motion((float)x, (float)y, w, h, scene_id, u, v);
            sp.gt.u[idx] = u;
            sp.gt.v[idx] = v;
            sp.img1.data[idx] = texture_signal((float)x, (float)y, scene_id);
            /* img2(x + u, y + v) ~ img1(x, y) => img2(x, y) = texture(x - u, y - v) */
            float ux = 0.0f, vx = 0.0f;
            true_motion((float)x, (float)y, w, h, scene_id, ux, vx);
            sp.img2.data[idx] = texture_signal((float)x - ux, (float)y - vx, scene_id);
        }
    }
    return sp;
}

FlowStats evaluate_flow(const FlowField &est, const FlowField &gt) {
    double epe_sum = 0.0;
    double mag_sum = 0.0;
    uint32_t cnt = 0;
    int margin = 8;
    for (int y = margin; y < est.h - margin; y++) {
        for (int x = margin; x < est.w - margin; x++) {
            size_t idx = (size_t)y * (size_t)est.w + (size_t)x;
            float du = est.u[idx] - gt.u[idx];
            float dv = est.v[idx] - gt.v[idx];
            epe_sum += (double)sqrtf(du * du + dv * dv);
            mag_sum += (double)sqrtf(est.u[idx] * est.u[idx] + est.v[idx] * est.v[idx]);
            cnt++;
        }
    }
    FlowStats st;
    st.mean_epe = cnt ? (float)(epe_sum / (double)cnt) : 0.0f;
    st.mean_mag = cnt ? (float)(mag_sum / (double)cnt) : 0.0f;
    st.valid_px = cnt;
    return st;
}
