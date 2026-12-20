#include "glorp_shim.h"
#include "nine_slice.hpp"
#include <math.h>
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

using namespace nineslice;

namespace {

constexpr int CANVAS_W = 256;
constexpr int CANVAS_H = 256;

inline uint8_t clampU8(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return static_cast<uint8_t>(v + 0.5f);
}

inline void writePremul(uint8_t* px, float r, float g, float b, float a) {
    px[0] = clampU8(r * a);
    px[1] = clampU8(g * a);
    px[2] = clampU8(b * a);
    px[3] = clampU8(a * 255.0f);
}

Surface makeUiSkin(int w, int h, float radius, int style) {
    uint8_t* buf = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(w * h * 4)));
    float cx = static_cast<float>(w) * 0.5f;
    float cy = static_cast<float>(h) * 0.5f;
    float hx = cx - radius - 0.5f;
    float hy = cy - radius - 0.5f;

    for (int y = 0; y < h; y++) {
        float py = static_cast<float>(y) + 0.5f;
        float dy = fabsf(py - cy) - hy;
        float qy = dy > 0.0f ? dy : 0.0f;
        for (int x = 0; x < w; x++) {
            float px = static_cast<float>(x) + 0.5f;
            float dx = fabsf(px - cx) - hx;
            float qx = dx > 0.0f ? dx : 0.0f;
            float outside = sqrtf(qx * qx + qy * qy);
            float inside = dx > dy ? dx : dy;
            if (inside > 0.0f) inside = 0.0f;
            float sdf = outside + inside - radius;

            float cov = 0.5f - sdf;
            if (cov < 0.0f) cov = 0.0f;
            if (cov > 1.0f) cov = 1.0f;

            float border = (sdf > -3.2f && sdf <= 0.5f) ? 1.0f : 0.0f;
            float innerLine = (sdf > -5.0f && sdf <= -3.2f) ? 1.0f : 0.0f;
            float vgrad = 1.0f - (py / static_cast<float>(h)) * 0.35f;

            float r = 0.0f, g = 0.0f, b = 0.0f;
            if (style == 0) {
                // Dark slate panel with cyan rim and diagonal weave center
                float weave = (((x + y) & 3) == 0) ? 10.0f : 0.0f;
                r = (28.0f + weave) * vgrad;
                g = (36.0f + weave) * vgrad;
                b = (54.0f + weave) * vgrad;
                if (border > 0.5f) { r = 72.0f; g = 196.0f; b = 236.0f; }
                else if (innerLine > 0.5f) { r = 18.0f; g = 24.0f; b = 36.0f; }
            } else if (style == 1) {
                // Ornamental golden RPG frame with checker edge trim
                float checker = (((x >> 1) ^ (y >> 1)) & 1) ? 26.0f : -10.0f;
                r = 68.0f * vgrad;
                g = 52.0f * vgrad;
                b = 42.0f * vgrad;
                if (border > 0.5f) { r = 216.0f + checker; g = 172.0f + checker; b = 78.0f; }
                else if (innerLine > 0.5f) { r = 112.0f; g = 82.0f; b = 38.0f; }
            } else {
                // Glowing pill button
                r = 44.0f * vgrad;
                g = 128.0f * vgrad;
                b = 216.0f * vgrad;
                if (border > 0.5f) { r = 164.0f; g = 224.0f; b = 255.0f; }
            }

            writePremul(&buf[(y * w + x) * 4], r, g, b, cov);
        }
    }
    return { w, h, buf };
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    size_t fbBytes = static_cast<size_t>(CANVAS_W * CANVAS_H * 4);
    uint8_t* fb = static_cast<uint8_t*>(glorp_malloc(fbBytes));
    if (!fb) return 1;

    for (int y = 0; y < CANVAS_H; y++) {
        for (int x = 0; x < CANVAS_W; x++) {
            uint8_t* p = &fb[(y * CANVAS_W + x) * 4];
            p[0] = static_cast<uint8_t>(12 + ((x ^ y) & 7));
            p[1] = static_cast<uint8_t>(14 + (y >> 4));
            p[2] = static_cast<uint8_t>(22 + (x >> 4));
            p[3] = 255;
        }
    }

    Surface canvas{ CANVAS_W, CANVAS_H, fb };
    Rect fullClip{ 0, 0, CANVAS_W, CANVAS_H };

    Surface skinSlate = makeUiSkin(48, 48, 10.0f, 0);
    Surface skinGold = makeUiSkin(40, 40, 8.0f, 1);
    Surface skinBtn = makeUiSkin(32, 32, 9.0f, 2);

    // 1. Main outer window (stretch edges + tiled center)
    NineSliceSpec mainWin{ skinSlate, { 14, 14, 14, 14 }, EdgeMode::Stretch, EdgeMode::Stretch, EdgeMode::Tile, 255, 255, 255, 248 };
    blitNineSlice(canvas, fullClip, { 10, 10, 236, 236 }, mainWin);

    // 2. Ornamental sub-dialog (TileFit edges + stretch center)
    NineSliceSpec subDlg{ skinGold, { 11, 11, 11, 11 }, EdgeMode::TileFit, EdgeMode::TileFit, EdgeMode::Stretch, 255, 255, 255, 245 };
    blitNineSlice(canvas, fullClip, { 24, 26, 208, 112 }, subDlg);

    // 3. Scissor-clipped inner scrollable cards
    Rect innerClip{ 32, 38, 192, 88 };
    NineSliceSpec card{ skinSlate, { 12, 12, 12, 12 }, EdgeMode::Tile, EdgeMode::Tile, EdgeMode::TileFit, 220, 240, 255, 230 };
    blitNineSlice(canvas, innerClip, { 28, 42, 92, 96 }, card);
    blitNineSlice(canvas, innerClip, { 126, 32, 104, 82 }, card);

    // 4. Row of 9-slice pill buttons (different tints & widths)
    NineSliceSpec btnOk{ skinBtn, { 10, 10, 10, 10 }, EdgeMode::Stretch, EdgeMode::Stretch, EdgeMode::Stretch, 120, 255, 180, 255 };
    NineSliceSpec btnCancel{ skinBtn, { 10, 10, 10, 10 }, EdgeMode::Stretch, EdgeMode::Stretch, EdgeMode::Stretch, 255, 130, 140, 255 };
    NineSliceSpec btnSmall{ skinBtn, { 10, 10, 10, 10 }, EdgeMode::Stretch, EdgeMode::Stretch, EdgeMode::None, 240, 210, 120, 255 };

    blitNineSlice(canvas, fullClip, { 24, 152, 96, 32 }, btnOk);
    blitNineSlice(canvas, fullClip, { 132, 152, 96, 32 }, btnCancel);
    // Degenerate narrow/short target testing proportional corner clamping
    blitNineSlice(canvas, fullClip, { 24, 196, 14, 28 }, btnSmall);
    blitNineSlice(canvas, fullClip, { 48, 196, 180, 14 }, btnOk);
    blitNineSlice(canvas, fullClip, { 48, 218, 180, 18 }, subDlg);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, fb, fbBytes);
    return h;
}
