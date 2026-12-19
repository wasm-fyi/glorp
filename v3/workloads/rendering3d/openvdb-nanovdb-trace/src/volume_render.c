#include "nanovdb.h"

static inline uint8_t to_srgb_u8(float x) {
    if (x <= 0.0f) return 0;
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float y = clampf(num / den, 0.0f, 1.0f);
    y = sqrtf(y);
    int iv = (int)(y * 255.0f + 0.5f);
    if (iv < 0) iv = 0;
    if (iv > 255) iv = 255;
    return (uint8_t)iv;
}

void render_nanovdb_view(const NanoGrid* g, int w, int h, Vec3 eye, Vec3 target, uint8_t* rgba_out, TraceStats* stats) {
    Vec3 forward = vnorm(vsub(target, eye));
    Vec3 right = vnorm(vcross(forward, v3(0.0f, 1.0f, 0.0f)));
    Vec3 up = vnorm(vcross(right, forward));
    Vec3 light_dir = vnorm(v3(0.65f, 0.72f, 0.45f));

    float aspect = (float)w / (float)h;
    float fov = 0.65f;

    for (int py = 0; py < h; ++py) {
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) / (float)h;
        for (int px = 0; px < w; ++px) {
            float ndc_x = (2.0f * ((float)px + 0.5f) / (float)w - 1.0f) * aspect;
            Vec3 dir = vnorm(vadd(forward, vadd(vscale(right, ndc_x * fov), vscale(up, ndc_y * fov))));

            Vec3 vol_rgb = v3(0, 0, 0);
            float trans = 1.0f;
            hdda_trace_ray(g, eye, dir, light_dir, &vol_rgb, &trans, stats);

            Vec3 bg = v3(0.05f, 0.07f, 0.12f + 0.08f * clampf(dir.y, 0.0f, 1.0f));
            Vec3 final_c = vadd(vol_rgb, vscale(bg, trans));

            size_t off = (size_t)(py * w + px) * 4;
            rgba_out[off + 0] = to_srgb_u8(final_c.x);
            rgba_out[off + 1] = to_srgb_u8(final_c.y);
            rgba_out[off + 2] = to_srgb_u8(final_c.z);
            rgba_out[off + 3] = 255;
        }
    }
}
