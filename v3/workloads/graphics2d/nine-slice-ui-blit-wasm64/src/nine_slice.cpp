#include "nine_slice.hpp"

namespace nineslice {

namespace {

inline int imin(int a, int b) { return a < b ? a : b; }
inline int imax(int a, int b) { return a > b ? a : b; }

inline void blendPremulPixel(
    uint8_t* dstPx,
    uint8_t sr, uint8_t sg, uint8_t sb, uint8_t sa,
    uint8_t tr, uint8_t tg, uint8_t tb, uint8_t ta
) {
    uint32_t r = (static_cast<uint32_t>(sr) * tr + 127u) / 255u;
    uint32_t g = (static_cast<uint32_t>(sg) * tg + 127u) / 255u;
    uint32_t b = (static_cast<uint32_t>(sb) * tb + 127u) / 255u;
    uint32_t a = (static_cast<uint32_t>(sa) * ta + 127u) / 255u;

    // Apply alpha tint attenuation to RGB as well
    if (ta < 255) {
        r = (r * ta + 127u) / 255u;
        g = (g * ta + 127u) / 255u;
        b = (b * ta + 127u) / 255u;
    }

    if (a == 0) return;
    if (a == 255) {
        dstPx[0] = static_cast<uint8_t>(r);
        dstPx[1] = static_cast<uint8_t>(g);
        dstPx[2] = static_cast<uint8_t>(b);
        dstPx[3] = 255;
        return;
    }

    uint32_t invA = 255u - a;
    dstPx[0] = static_cast<uint8_t>(imin(255, static_cast<int>(r + (dstPx[0] * invA + 127u) / 255u)));
    dstPx[1] = static_cast<uint8_t>(imin(255, static_cast<int>(g + (dstPx[1] * invA + 127u) / 255u)));
    dstPx[2] = static_cast<uint8_t>(imin(255, static_cast<int>(b + (dstPx[2] * invA + 127u) / 255u)));
    dstPx[3] = static_cast<uint8_t>(imin(255, static_cast<int>(a + (dstPx[3] * invA + 127u) / 255u)));
}

void sampleBilinearSubrect(
    const Surface& src,
    const Rect& sr,
    float u, float v,
    uint8_t& outR, uint8_t& outG, uint8_t& outB, uint8_t& outA
) {
    float fx = u * static_cast<float>(sr.w) - 0.5f;
    float fy = v * static_cast<float>(sr.h) - 0.5f;
    if (fx < 0.0f) fx = 0.0f;
    if (fy < 0.0f) fy = 0.0f;
    float maxX = static_cast<float>(sr.w - 1);
    float maxY = static_cast<float>(sr.h - 1);
    if (fx > maxX) fx = maxX;
    if (fy > maxY) fy = maxY;

    int x0 = static_cast<int>(fx);
    int y0 = static_cast<int>(fy);
    int x1 = imin(x0 + 1, sr.w - 1);
    int y1 = imin(y0 + 1, sr.h - 1);
    float tx = fx - static_cast<float>(x0);
    float ty = fy - static_cast<float>(y0);

    const uint8_t* p00 = &src.rgba[((sr.y + y0) * src.w + (sr.x + x0)) * 4];
    const uint8_t* p10 = &src.rgba[((sr.y + y0) * src.w + (sr.x + x1)) * 4];
    const uint8_t* p01 = &src.rgba[((sr.y + y1) * src.w + (sr.x + x0)) * 4];
    const uint8_t* p11 = &src.rgba[((sr.y + y1) * src.w + (sr.x + x1)) * 4];

    float w00 = (1.0f - tx) * (1.0f - ty);
    float w10 = tx * (1.0f - ty);
    float w01 = (1.0f - tx) * ty;
    float w11 = tx * ty;

    outR = static_cast<uint8_t>(p00[0] * w00 + p10[0] * w10 + p01[0] * w01 + p11[0] * w11 + 0.5f);
    outG = static_cast<uint8_t>(p00[1] * w00 + p10[1] * w10 + p01[1] * w01 + p11[1] * w11 + 0.5f);
    outB = static_cast<uint8_t>(p00[2] * w00 + p10[2] * w10 + p01[2] * w01 + p11[2] * w11 + 0.5f);
    outA = static_cast<uint8_t>(p00[3] * w00 + p10[3] * w10 + p01[3] * w01 + p11[3] * w11 + 0.5f);
}

void blitCell(
    Surface& dst,
    const Rect& clip,
    const Surface& src,
    const Rect& sr,
    const Rect& dr,
    EdgeMode modeX,
    EdgeMode modeY,
    uint8_t tr, uint8_t tg, uint8_t tb, uint8_t ta
) {
    if (sr.w <= 0 || sr.h <= 0 || dr.w <= 0 || dr.h <= 0) return;
    if (modeX == EdgeMode::None || modeY == EdgeMode::None) return;

    int x0 = imax(dr.x, clip.x);
    int y0 = imax(dr.y, clip.y);
    int x1 = imin(dr.x + dr.w, clip.x + clip.w);
    int y1 = imin(dr.y + dr.h, clip.y + clip.h);
    if (x0 >= x1 || y0 >= y1) return;

    int tileCountX = 1;
    int tileCountY = 1;
    if (modeX == EdgeMode::TileFit) {
        tileCountX = imax(1, (dr.w + sr.w / 2) / sr.w);
    }
    if (modeY == EdgeMode::TileFit) {
        tileCountY = imax(1, (dr.h + sr.h / 2) / sr.h);
    }

    for (int y = y0; y < y1; y++) {
        int dy = y - dr.y;
        float v = 0.0f;
        int sy = 0;
        bool exactY = false;

        if (modeY == EdgeMode::Tile) {
            sy = dy % sr.h;
            exactY = true;
        } else if (modeY == EdgeMode::TileFit) {
            float fy = (static_cast<float>(dy) + 0.5f) * static_cast<float>(tileCountY) / static_cast<float>(dr.h);
            v = fy - static_cast<int>(fy);
        } else {
            if (dr.h == sr.h) {
                sy = dy;
                exactY = true;
            } else {
                v = (static_cast<float>(dy) + 0.5f) / static_cast<float>(dr.h);
            }
        }

        for (int x = x0; x < x1; x++) {
            int dx = x - dr.x;
            float u = 0.0f;
            int sx = 0;
            bool exactX = false;

            if (modeX == EdgeMode::Tile) {
                sx = dx % sr.w;
                exactX = true;
            } else if (modeX == EdgeMode::TileFit) {
                float fx = (static_cast<float>(dx) + 0.5f) * static_cast<float>(tileCountX) / static_cast<float>(dr.w);
                u = fx - static_cast<int>(fx);
            } else {
                if (dr.w == sr.w) {
                    sx = dx;
                    exactX = true;
                } else {
                    u = (static_cast<float>(dx) + 0.5f) / static_cast<float>(dr.w);
                }
            }

            uint8_t r, g, b, a;
            if (exactX && exactY) {
                const uint8_t* sp = &src.rgba[((sr.y + sy) * src.w + (sr.x + sx)) * 4];
                r = sp[0];
                g = sp[1];
                b = sp[2];
                a = sp[3];
            } else {
                if (exactX) u = (static_cast<float>(sx) + 0.5f) / static_cast<float>(sr.w);
                if (exactY) v = (static_cast<float>(sy) + 0.5f) / static_cast<float>(sr.h);
                sampleBilinearSubrect(src, sr, u, v, r, g, b, a);
            }

            blendPremulPixel(&dst.rgba[(y * dst.w + x) * 4], r, g, b, a, tr, tg, tb, ta);
        }
    }
}

} // namespace

void computeGrid(
    const Rect& srcRect,
    const Rect& dstRect,
    const Insets& insets,
    Rect outSrc[9],
    Rect outDst[9]
) {
    int sl = imin(insets.left, srcRect.w);
    int sr = imin(insets.right, srcRect.w - sl);
    int st = imin(insets.top, srcRect.h);
    int sb = imin(insets.bottom, srcRect.h - st);
    int smw = imax(0, srcRect.w - sl - sr);
    int smh = imax(0, srcRect.h - st - sb);

    int dl = sl;
    int dr = sr;
    if (dl + dr > dstRect.w && (dl + dr) > 0) {
        int total = dl + dr;
        dl = (dstRect.w * dl) / total;
        dr = dstRect.w - dl;
    }
    int dt = st;
    int db = sb;
    if (dt + db > dstRect.h && (dt + db) > 0) {
        int total = dt + db;
        dt = (dstRect.h * dt) / total;
        db = dstRect.h - dt;
    }
    int dmw = imax(0, dstRect.w - dl - dr);
    int dmh = imax(0, dstRect.h - dt - db);

    const int sx[3] = { srcRect.x, srcRect.x + sl, srcRect.x + sl + smw };
    const int sw[3] = { sl, smw, sr };
    const int sy[3] = { srcRect.y, srcRect.y + st, srcRect.y + st + smh };
    const int sh[3] = { st, smh, sb };

    const int dx[3] = { dstRect.x, dstRect.x + dl, dstRect.x + dl + dmw };
    const int dw[3] = { dl, dmw, dr };
    const int dy[3] = { dstRect.y, dstRect.y + dt, dstRect.y + dt + dmh };
    const int dh[3] = { dt, dmh, db };

    for (int row = 0; row < 3; row++) {
        for (int col = 0; col < 3; col++) {
            int idx = row * 3 + col;
            outSrc[idx] = { sx[col], sy[row], sw[col], sh[row] };
            outDst[idx] = { dx[col], dy[row], dw[col], dh[row] };
        }
    }
}

void blitNineSlice(
    Surface& dst,
    const Rect& scissor,
    const Rect& dstRect,
    const NineSliceSpec& spec
) {
    Rect clip{
        imax(0, scissor.x),
        imax(0, scissor.y),
        0,
        0
    };
    int cx1 = imin(dst.w, scissor.x + scissor.w);
    int cy1 = imin(dst.h, scissor.y + scissor.h);
    clip.w = imax(0, cx1 - clip.x);
    clip.h = imax(0, cy1 - clip.y);
    if (clip.w <= 0 || clip.h <= 0) return;

    Rect srcCells[9];
    Rect dstCells[9];
    computeGrid({ 0, 0, spec.src.w, spec.src.h }, dstRect, spec.insets, srcCells, dstCells);

    for (int row = 0; row < 3; row++) {
        for (int col = 0; col < 3; col++) {
            int idx = row * 3 + col;
            EdgeMode mx = EdgeMode::Stretch;
            EdgeMode my = EdgeMode::Stretch;
            if (row == 1 && col == 1) {
                mx = spec.centerMode;
                my = spec.centerMode;
            } else if (col == 1) {
                mx = spec.horizMode;
            } else if (row == 1) {
                my = spec.vertMode;
            }
            blitCell(
                dst, clip, spec.src, srcCells[idx], dstCells[idx],
                mx, my, spec.tintR, spec.tintG, spec.tintB, spec.tintA
            );
        }
    }
}

} // namespace nineslice
