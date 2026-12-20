#include "glorp_shim.h"
#include "yuv420.hpp"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

using namespace video;

namespace {

constexpr int FRAME_W = 160;
constexpr int FRAME_H = 120;

void fillTestFrame(uint8_t* rgb, int w, int h, int stride, int frameIdx) {
    // Procedural video frame: SMPTE top bar + diagonal plasma wave + moving color square
    const int boxX = 24 + (frameIdx * 13) % (w - 56);
    const int boxY = 36 + (frameIdx * 9) % (h - 60);

    for (int y = 0; y < h; y++) {
        uint8_t* row = rgb + static_cast<size_t>(y) * stride;
        for (int x = 0; x < w; x++) {
            uint8_t r, g, b;
            if (y < h / 5) {
                // 8-bar SMPTE color bands
                int bar = (x * 8) / w;
                static constexpr uint8_t kBars[8][3] = {
                    {191, 191, 191}, {191, 191, 0}, {0, 191, 191}, {0, 191, 0},
                    {191, 0, 191},   {191, 0, 0},   {0, 0, 191},   {16, 16, 16},
                };
                r = kBars[bar & 7][0];
                g = kBars[bar & 7][1];
                b = kBars[bar & 7][2];
            } else if (x >= boxX && x < boxX + 32 && y >= boxY && y < boxY + 24) {
                // High-chroma moving overlay
                int lx = x - boxX;
                int ly = y - boxY;
                r = static_cast<uint8_t>(220 - ly * 4);
                g = static_cast<uint8_t>(30 + lx * 6);
                b = static_cast<uint8_t>(80 + ((lx ^ ly) << 2));
            } else {
                // Smooth diagonal video gradient + subtle luma texture
                int t = x + y + frameIdx * 17;
                r = static_cast<uint8_t>((x * 255) / w);
                g = static_cast<uint8_t>((y * 255) / h);
                b = static_cast<uint8_t>((t * 3) & 255);
            }
            row[x * 3 + 0] = r;
            row[x * 3 + 1] = g;
            row[x * 3 + 2] = b;
        }
    }
}

uint64_t verifyKats() {
    // 1. 4x4 uniform black and white checks under BT.601 studio & full-range
    uint8_t rgb4[4 * 4 * 3];
    uint8_t y4[16], u4[4], v4[4];
    Rgb24View src4{ rgb4, 4, 4, 12 };
    Yuv420Planar dst4{ y4, u4, v4, 4, 4, 4, 2 };

    memset(rgb4, 0, sizeof(rgb4));
    if (!convertRgb24ToYuv420(src4, dst4, ColorMatrix::BT601_Studio)) return 0xDEAD0001;
    if (y4[0] != 16 || u4[0] != 128 || v4[0] != 128) return 0xDEAD0002;

    if (!convertRgb24ToYuv420(src4, dst4, ColorMatrix::BT601_Full)) return 0xDEAD0003;
    if (y4[0] != 0 || u4[0] != 128 || v4[0] != 128) return 0xDEAD0004;

    memset(rgb4, 255, sizeof(rgb4));
    if (!convertRgb24ToYuv420(src4, dst4, ColorMatrix::BT601_Studio)) return 0xDEAD0005;
    if (y4[0] != 235 || u4[0] != 128 || v4[0] != 128) return 0xDEAD0006;

    // 2. Odd-dimension 17x15 frame with chroma plane cw=9, ch=8 and stride padding
    constexpr int OW = 17, OH = 15, OS = 56;
    constexpr int OCW = (OW + 1) / 2, OCH = (OH + 1) / 2;
    uint8_t oddRgb[OH * OS];
    uint8_t oddRecon[OH * OS];
    uint8_t oddY[OH * OW], oddU[OCH * OCW], oddV[OCH * OCW];
    fillTestFrame(oddRgb, OW, OH, OS, 1);

    Rgb24View oddSrc{ oddRgb, OW, OH, OS };
    Yuv420Planar oddDst{ oddY, oddU, oddV, OW, OH, OW, OCW };
    if (!convertRgb24ToYuv420(oddSrc, oddDst, ColorMatrix::BT709_Studio)) return 0xDEAD0007;
    if (!reconstructYuv420ToRgb24(oddDst, oddRecon, OS, ColorMatrix::BT709_Studio)) return 0xDEAD0008;

    Rgb24View reconView{ oddRecon, OW, OH, OS };
    uint64_t sad = computeRgbSad(oddSrc, reconView);
    if (sad == 0 || sad > static_cast<uint64_t>(OW * OH * 45)) return 0xDEAD0009;

    return glorp_fnv1a64_u64(glorp_fnv1a64_init(), sad);
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t kat = verifyKats();
    if ((kat & 0xFFFF0000ULL) == 0xDEAD0000ULL && (kat >> 32) == 0) return kat;

    const int rgbStride = FRAME_W * 3 + 4; // non-tight scanline stride
    const int cw = (FRAME_W + 1) >> 1;
    const int ch = (FRAME_H + 1) >> 1;

    uint8_t* rgbBuf = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(FRAME_H) * rgbStride));
    uint8_t* reconBuf = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(FRAME_H) * rgbStride));
    uint8_t* yPlane = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(FRAME_W) * FRAME_H));
    uint8_t* uPlane = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(cw) * ch));
    uint8_t* vPlane = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(cw) * ch));
    if (!rgbBuf || !reconBuf || !yPlane || !uPlane || !vPlane) return 0xDEAD0010;

    Rgb24View src{ rgbBuf, FRAME_W, FRAME_H, rgbStride };
    Rgb24View recon{ reconBuf, FRAME_W, FRAME_H, rgbStride };
    Yuv420Planar dst{ yPlane, uPlane, vPlane, FRAME_W, FRAME_H, FRAME_W, cw };

    uint64_t h = kat;
    static constexpr ColorMatrix kModes[3] = {
        ColorMatrix::BT601_Studio,
        ColorMatrix::BT709_Studio,
        ColorMatrix::BT601_Full,
    };

    for (int frame = 0; frame < 6; frame++) {
        ColorMatrix mode = kModes[frame % 3];
        fillTestFrame(rgbBuf, FRAME_W, FRAME_H, rgbStride, frame);
        if (!convertRgb24ToYuv420(src, dst, mode)) return 0xDEAD0011;

        h = XXH64(yPlane, static_cast<size_t>(FRAME_W) * FRAME_H, h);
        h = XXH64(uPlane, static_cast<size_t>(cw) * ch, h);
        h = XXH64(vPlane, static_cast<size_t>(cw) * ch, h);

        if (!reconstructYuv420ToRgb24(dst, reconBuf, rgbStride, mode)) return 0xDEAD0012;
        uint64_t sad = computeRgbSad(src, recon);
        h = glorp_fnv1a64_u64(h, sad);
    }

    return h;
}
