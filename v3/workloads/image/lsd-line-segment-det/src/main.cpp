#include "lsd.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "xxhash.h"

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

static float dist_point_to_seg(float px, float py, float x1, float y1, float x2, float y2) {
    float vx = x2 - x1;
    float vy = y2 - y1;
    float wx = px - x1;
    float wy = py - y1;
    float len2 = vx * vx + vy * vy;
    float t = (len2 > 1e-6f) ? (wx * vx + wy * vy) / len2 : 0.0f;
    if (t < 0.0f) t = 0.0f;
    if (t > 1.0f) t = 1.0f;
    float dx = px - (x1 + t * vx);
    float dy = py - (y1 + t * vy);
    return sqrtf(dx * dx + dy * dy);
}

static void draw_aa_line(lsd::ImageF& img, float x1, float y1, float x2, float y2,
                         float half_w, float val) {
    int x0 = static_cast<int>(floorf((x1 < x2 ? x1 : x2) - half_w - 2.0f));
    int x3 = static_cast<int>(ceilf((x1 > x2 ? x1 : x2) + half_w + 2.0f));
    int y0 = static_cast<int>(floorf((y1 < y2 ? y1 : y2) - half_w - 2.0f));
    int y3 = static_cast<int>(ceilf((y1 > y2 ? y1 : y2) + half_w + 2.0f));
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x3 >= img.width) x3 = img.width - 1;
    if (y3 >= img.height) y3 = img.height - 1;

    for (int y = y0; y <= y3; ++y) {
        for (int x = x0; x <= x3; ++x) {
            float d = dist_point_to_seg(static_cast<float>(x), static_cast<float>(y), x1, y1, x2, y2);
            if (d <= half_w + 1.2f) {
                float cov = 1.0f - (d - half_w) / 1.2f;
                if (cov > 1.0f) cov = 1.0f;
                if (cov < 0.0f) cov = 0.0f;
                float& dst = img.at(x, y);
                dst = dst * (1.0f - cov) + val * cov;
            }
        }
    }
}

static void synthesize_architectural_scene(lsd::ImageF& img, int w, int h) {
    img.alloc(w, h);
    /* Textured subtle background using Perlin noise */
    for (int y = 0; y < h; ++y) {
        float fy = static_cast<float>(y) / static_cast<float>(h);
        for (int x = 0; x < w; ++x) {
            float fx = static_cast<float>(x) / static_cast<float>(w);
            float n = stb_perlin_fbm_noise3(fx * 6.0f, fy * 6.0f, 0.42f, 2.0f, 0.5f, 3);
            img.at(x, y) = 42.0f + 18.0f * fx + 12.0f * fy + 10.0f * n;
        }
    }

    /* Rotated polygon / wireframe truss */
    float cx = 96.0f, cy = 96.0f;
    float r = 64.0f;
    for (int k = 0; k < 6; ++k) {
        float a0 = static_cast<float>(k) * (lsd::kTwoPi / 6.0f) + 0.28f;
        float a1 = static_cast<float>(k + 1) * (lsd::kTwoPi / 6.0f) + 0.28f;
        draw_aa_line(img, cx + r * cosf(a0), cy + r * sinf(a0),
                     cx + r * cosf(a1), cy + r * sinf(a1), 1.0f, 225.0f);
        draw_aa_line(img, cx + 12.0f * cosf(a0), cy + 12.0f * sinf(a0),
                     cx + r * cosf(a0), cy + r * sinf(a0), 0.9f, 200.0f);
    }

    /* Architectural perspective facade & diagonal cross-braces */
    draw_aa_line(img, 18.0f, 24.0f, 174.0f, 24.0f, 1.1f, 240.0f);
    draw_aa_line(img, 18.0f, 168.0f, 174.0f, 168.0f, 1.1f, 240.0f);
    draw_aa_line(img, 18.0f, 24.0f, 18.0f, 168.0f, 1.1f, 240.0f);
    draw_aa_line(img, 174.0f, 24.0f, 174.0f, 168.0f, 1.1f, 240.0f);
    draw_aa_line(img, 22.0f, 28.0f, 82.0f, 162.0f, 0.9f, 15.0f);
    draw_aa_line(img, 170.0f, 28.0f, 110.0f, 162.0f, 0.9f, 15.0f);
}

static void canonicalize_segments(lsd::LsdSegment* segs, int n) {
    for (int i = 0; i < n; ++i) {
        if (segs[i].x1 > segs[i].x2 || (segs[i].x1 == segs[i].x2 && segs[i].y1 > segs[i].y2)) {
            float tx = segs[i].x1, ty = segs[i].y1;
            segs[i].x1 = segs[i].x2;
            segs[i].y1 = segs[i].y2;
            segs[i].x2 = tx;
            segs[i].y2 = ty;
        }
    }
    for (int i = 1; i < n; ++i) {
        lsd::LsdSegment key = segs[i];
        int j = i - 1;
        while (j >= 0 && (segs[j].x1 > key.x1 ||
               (segs[j].x1 == key.x1 && segs[j].y1 > key.y1))) {
            segs[j + 1] = segs[j];
            --j;
        }
        segs[j + 1] = key;
    }
}

} // namespace

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    lsd::ImageF scene;
    synthesize_architectural_scene(scene, 192, 192);

    lsd::LsdParams params;
    lsd::LsdResult res = lsd::detect_lines_lsd(scene, params);

    /* Self-check: a 192x192 wireframe+facade scene must yield >= 15 validated segments */
    if (res.num_segments < 15) {
        return 0xDEAD000200000000ULL | static_cast<uint64_t>(res.num_segments);
    }

    canonicalize_segments(res.segments.data, res.num_segments);

    uint64_t acc = XXH64(nullptr, 0, 0x4C53445F4E4641ULL);
    int32_t qbuf[6];
    double total_len = 0.0;
    for (int i = 0; i < res.num_segments; ++i) {
        const lsd::LsdSegment& s = res.segments[i];
        float dx = s.x2 - s.x1;
        float dy = s.y2 - s.y1;
        total_len += static_cast<double>(sqrtf(dx * dx + dy * dy));
        qbuf[0] = static_cast<int32_t>(s.x1 * 100.0f);
        qbuf[1] = static_cast<int32_t>(s.y1 * 100.0f);
        qbuf[2] = static_cast<int32_t>(s.x2 * 100.0f);
        qbuf[3] = static_cast<int32_t>(s.y2 * 100.0f);
        qbuf[4] = static_cast<int32_t>(s.width * 100.0f);
        qbuf[5] = static_cast<int32_t>(s.log_nfa * 100.0f);
        acc = XXH64(qbuf, sizeof(qbuf), acc);
    }

    uint64_t summary[6];
    summary[0] = acc;
    summary[1] = static_cast<uint64_t>(res.num_segments);
    summary[2] = static_cast<uint64_t>(res.total_regions_grown);
    summary[3] = static_cast<uint64_t>(res.rejected_density);
    summary[4] = static_cast<uint64_t>(res.rejected_nfa);
    summary[5] = static_cast<uint64_t>(total_len * 100.0);

    return XXH64(summary, sizeof(summary), 0xA11CE5E600000001ULL);
}
