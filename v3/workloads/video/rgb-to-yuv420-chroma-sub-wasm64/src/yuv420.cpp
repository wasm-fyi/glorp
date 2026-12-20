#include "yuv420.hpp"

namespace video {

namespace {

struct MatrixCoeffs {
    // Q8 fixed-point coefficients: Y = ((ry*R + gy*G + by*B + 128) >> 8) + yOffset
    int32_t ry, gy, by, yOffset;
    int32_t ru, gu, bu;
    int32_t rv, gv, bv;
    int32_t yMin, yMax;
    int32_t cMin, cMax;
    // Inverse Q8 coefficients for YUV -> RGB reconstruction
    int32_t yScale;
    int32_t crToR;
    int32_t cbToG;
    int32_t crToG;
    int32_t cbToB;
    int32_t invYBias;
};

constexpr MatrixCoeffs kMatrices[3] = {
    // BT.601 Studio (16..235 / 16..240)
    {
        66, 129, 25, 16,
        -38, -74, 112,
        112, -94, -18,
        16, 235, 16, 240,
        298, 409, -100, -208, 516, 16
    },
    // BT.709 Studio (16..235 / 16..240)
    {
        47, 157, 16, 16,
        -26, -86, 112,
        112, -102, -10,
        16, 235, 16, 240,
        298, 459, -55, -136, 541, 16
    },
    // BT.601 Full-Range (0..255)
    {
        77, 150, 29, 0,
        -43, -85, 128,
        128, -107, -21,
        0, 255, 0, 255,
        256, 359, -88, -183, 454, 0
    },
};

inline uint8_t clampRange(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) return static_cast<uint8_t>(lo);
    if (v > hi) return static_cast<uint8_t>(hi);
    return static_cast<uint8_t>(v);
}

inline uint8_t clampU8(int32_t v) {
    return clampRange(v, 0, 255);
}

inline uint8_t evalY(int32_t r, int32_t g, int32_t b, const MatrixCoeffs& m) {
    int32_t y = ((m.ry * r + m.gy * g + m.by * b + 128) >> 8) + m.yOffset;
    return clampRange(y, m.yMin, m.yMax);
}

inline void evalChromaBox(int32_t rSum, int32_t gSum, int32_t bSum, const MatrixCoeffs& m, uint8_t& outU, uint8_t& outV) {
    // 2x2 box average with rounding: (sum + 2) >> 2
    int32_t r = (rSum + 2) >> 2;
    int32_t g = (gSum + 2) >> 2;
    int32_t b = (bSum + 2) >> 2;
    int32_t u = ((m.ru * r + m.gu * g + m.bu * b + 128) >> 8) + 128;
    int32_t v = ((m.rv * r + m.gv * g + m.bv * b + 128) >> 8) + 128;
    outU = clampRange(u, m.cMin, m.cMax);
    outV = clampRange(v, m.cMin, m.cMax);
}

} // namespace

bool convertRgb24ToYuv420(const Rgb24View& src, Yuv420Planar& dst, ColorMatrix matrix) {
    if (!src.data || !dst.y || !dst.u || !dst.v) return false;
    if (src.width <= 0 || src.height <= 0) return false;
    if (src.stride < src.width * 3) return false;

    const int w = src.width;
    const int h = src.height;
    const int cw = (w + 1) >> 1;
    const int ch = (h + 1) >> 1;
    if (dst.width != w || dst.height != h) return false;
    if (dst.yStride < w || dst.cStride < cw) return false;

    const MatrixCoeffs& m = kMatrices[static_cast<int>(matrix) % 3];

    // Process 2 scanlines at a time so each 2x2 chroma block reads directly from paired RGB rows.
    for (int y = 0; y < h; y += 2) {
        const uint8_t* row0 = src.data + static_cast<size_t>(y) * src.stride;
        const uint8_t* row1 = (y + 1 < h) ? (src.data + static_cast<size_t>(y + 1) * src.stride) : row0;

        uint8_t* yRow0 = dst.y + static_cast<size_t>(y) * dst.yStride;
        uint8_t* yRow1 = (y + 1 < h) ? (dst.y + static_cast<size_t>(y + 1) * dst.yStride) : nullptr;
        uint8_t* uRow = dst.u + static_cast<size_t>(y >> 1) * dst.cStride;
        uint8_t* vRow = dst.v + static_cast<size_t>(y >> 1) * dst.cStride;

        int cx = 0;
        for (int x = 0; x + 1 < w; x += 2, cx++) {
            const uint8_t* p00 = row0 + x * 3;
            const uint8_t* p01 = p00 + 3;
            const uint8_t* p10 = row1 + x * 3;
            const uint8_t* p11 = p10 + 3;

            yRow0[x]     = evalY(p00[0], p00[1], p00[2], m);
            yRow0[x + 1] = evalY(p01[0], p01[1], p01[2], m);
            if (yRow1) {
                yRow1[x]     = evalY(p10[0], p10[1], p10[2], m);
                yRow1[x + 1] = evalY(p11[0], p11[1], p11[2], m);
            }

            int32_t rSum = p00[0] + p01[0] + p10[0] + p11[0];
            int32_t gSum = p00[1] + p01[1] + p10[1] + p11[1];
            int32_t bSum = p00[2] + p01[2] + p10[2] + p11[2];
            evalChromaBox(rSum, gSum, bSum, m, uRow[cx], vRow[cx]);
        }

        // Odd trailing column: replicate rightmost pixel horizontally
        if (w & 1) {
            const int x = w - 1;
            const uint8_t* p00 = row0 + x * 3;
            const uint8_t* p10 = row1 + x * 3;
            yRow0[x] = evalY(p00[0], p00[1], p00[2], m);
            if (yRow1) {
                yRow1[x] = evalY(p10[0], p10[1], p10[2], m);
            }
            int32_t rSum = 2 * (p00[0] + p10[0]);
            int32_t gSum = 2 * (p00[1] + p10[1]);
            int32_t bSum = 2 * (p00[2] + p10[2]);
            evalChromaBox(rSum, gSum, bSum, m, uRow[cx], vRow[cx]);
        }
    }

    (void)ch;
    return true;
}

bool reconstructYuv420ToRgb24(const Yuv420Planar& src, uint8_t* dstRgb, int dstStride, ColorMatrix matrix) {
    if (!src.y || !src.u || !src.v || !dstRgb) return false;
    if (src.width <= 0 || src.height <= 0 || dstStride < src.width * 3) return false;

    const MatrixCoeffs& m = kMatrices[static_cast<int>(matrix) % 3];
    for (int y = 0; y < src.height; y++) {
        const uint8_t* yRow = src.y + static_cast<size_t>(y) * src.yStride;
        const uint8_t* uRow = src.u + static_cast<size_t>(y >> 1) * src.cStride;
        const uint8_t* vRow = src.v + static_cast<size_t>(y >> 1) * src.cStride;
        uint8_t* out = dstRgb + static_cast<size_t>(y) * dstStride;

        for (int x = 0; x < src.width; x++) {
            int32_t yy = static_cast<int32_t>(yRow[x]) - m.invYBias;
            int32_t cb = static_cast<int32_t>(uRow[x >> 1]) - 128;
            int32_t cr = static_cast<int32_t>(vRow[x >> 1]) - 128;
            int32_t c = m.yScale * yy;

            out[x * 3 + 0] = clampU8((c + m.crToR * cr + 128) >> 8);
            out[x * 3 + 1] = clampU8((c + m.cbToG * cb + m.crToG * cr + 128) >> 8);
            out[x * 3 + 2] = clampU8((c + m.cbToB * cb + 128) >> 8);
        }
    }
    return true;
}

uint64_t computeRgbSad(const Rgb24View& a, const Rgb24View& b) {
    uint64_t sad = 0;
    for (int y = 0; y < a.height; y++) {
        const uint8_t* pa = a.data + static_cast<size_t>(y) * a.stride;
        const uint8_t* pb = b.data + static_cast<size_t>(y) * b.stride;
        for (int x = 0; x < a.width * 3; x++) {
            int32_t d = static_cast<int32_t>(pa[x]) - static_cast<int32_t>(pb[x]);
            sad += static_cast<uint64_t>(d < 0 ? -d : d);
        }
    }
    return sad;
}

} // namespace video
