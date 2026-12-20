#include "structures.hpp"
#include <math.h>

namespace fdtd {

static void paintDielectricDisk(YeeGrid* g, float cx, float cy, float rad, float epsR) {
    const int x0 = static_cast<int>(floorf(cx - rad - 1.0f));
    const int x1 = static_cast<int>(ceilf(cx + rad + 1.0f));
    const int y0 = static_cast<int>(floorf(cy - rad - 1.0f));
    const int y1 = static_cast<int>(ceilf(cy + rad + 1.0f));
    const float r2 = rad * rad;

    for (int y = y0; y <= y1; ++y) {
        if (y < PML_W || y >= NY - PML_W) continue;
        for (int x = x0; x <= x1; ++x) {
            if (x < PML_W || x >= NX - PML_W) continue;
            const float dx = static_cast<float>(x) - cx;
            const float dy = static_cast<float>(y) - cy;
            if (dx * dx + dy * dy <= r2) {
                setDielectricCell(g, x, y, epsR, 0.0f);
            }
        }
    }
}

static inline float maxf32(float a, float b) { return a > b ? a : b; }
static inline int roundToInt(float x) { return static_cast<int>(x >= 0.0f ? (x + 0.5f) : (x - 0.5f)); }

static void paintPecLine(YeeGrid* g, float x0, float y0, float x1, float y1, int thickness) {
    const float dx = x1 - x0;
    const float dy = y1 - y0;
    const float steps = maxf32(fabsf(dx), fabsf(dy)) * 2.0f + 1.0f;
    const int n = static_cast<int>(steps);
    for (int i = 0; i <= n; ++i) {
        const float t = static_cast<float>(i) / static_cast<float>(n);
        const int cx = roundToInt(x0 + dx * t);
        const int cy = roundToInt(y0 + dy * t);
        for (int oy = -thickness; oy <= thickness; ++oy) {
            for (int ox = -thickness; ox <= thickness; ++ox) {
                setPecCell(g, cx + ox, cy + oy);
            }
        }
    }
}

// Builds a 2D square-lattice silicon photonic crystal (eps_r = 11.5)
// with a 90-degree line-defect waveguide bend.
void buildPhotonicCrystalBend(YeeGrid* g) {
    resetGridFields(g);
    constexpr int A = 8;        // Lattice constant in Yee cells
    constexpr float R = 1.65f;  // Dielectric rod radius
    constexpr float EPS_SI = 11.5f;

    // Bend corner at grid cell (92, 68)
    constexpr int TURN_IX = 11; // 11 * 8 = 88
    constexpr int TURN_JY = 8;  // 8 * 8 = 64

    for (int jy = 3; jy <= 14; ++jy) {
        for (int ix = 3; ix <= 16; ++ix) {
            // Carve horizontal input waveguide (jy == TURN_JY, ix <= TURN_IX)
            if (jy == TURN_JY && ix <= TURN_IX) continue;
            // Carve vertical output waveguide (ix == TURN_IX, jy >= TURN_JY)
            if (ix == TURN_IX && jy >= TURN_JY) continue;
            paintDielectricDisk(
                g,
                static_cast<float>(ix * A),
                static_cast<float>(jy * A),
                R,
                EPS_SI
            );
        }
    }
    // Corner matching scatterer rod to reduce 90-deg bend reflection
    paintDielectricDisk(
        g,
        static_cast<float>(TURN_IX * A + 5),
        static_cast<float>(TURN_JY * A - 5),
        1.15f,
        EPS_SI
    );
}

// Builds a PEC flared microwave horn antenna feeding a plano-convex dielectric lens.
void buildHornAntennaLens(YeeGrid* g) {
    resetGridFields(g);
    const float cy = 0.5f * static_cast<float>(NY);

    // Parallel-plate waveguide throat from x=22..44, y=cy +- 6
    paintPecLine(g, 22.0f, cy - 6.0f, 44.0f, cy - 6.0f, 1);
    paintPecLine(g, 22.0f, cy + 6.0f, 44.0f, cy + 6.0f, 1);
    // Back reflector shorting plate
    paintPecLine(g, 22.0f, cy - 6.0f, 22.0f, cy + 6.0f, 1);
    // Flared horn aperture walls from x=44..72, opening to +-20 cells
    paintPecLine(g, 44.0f, cy - 6.0f, 72.0f, cy - 20.0f, 1);
    paintPecLine(g, 44.0f, cy + 6.0f, 72.0f, cy + 20.0f, 1);

    // Plano-convex acrylic microwave lens (eps_r = 2.65) in front of horn at x=82..94
    for (int y = PML_W; y < NY - PML_W; ++y) {
        const float dy = static_cast<float>(y) - cy;
        if (fabsf(dy) > 22.0f) continue;
        // Parabolic convex front surface
        const float xRight = 93.0f - 0.022f * dy * dy;
        for (int x = 82; x <= static_cast<int>(xRight); ++x) {
            setDielectricCell(g, x, y, 2.65f, 0.002f);
        }
    }
}

void sampleArcPoynting(const YeeGrid* g, int cx, int cy, float radius, float* outFlux) {
    for (int k = 0; k < N_ARC_DETECTORS; ++k) {
        const float angle = -1.2f + (2.4f * static_cast<float>(k)) / static_cast<float>(N_ARC_DETECTORS - 1);
        const float ux = cosf(angle);
        const float uy = sinf(angle);
        const int x = cx + roundToInt(radius * ux);
        const int y = cy + roundToInt(radius * uy);
        if (x > 1 && x < NX - 2 && y > 1 && y < NY - 2) {
            const int idx = y * NX + x;
            const float ez = g->ez[idx];
            const float hx = 0.5f * (g->hx[idx] + g->hx[idx - NX]);
            const float hy = 0.5f * (g->hy[idx] + g->hy[idx - 1]);
            // Poynting vector S = E x H = (-Ez * Hy, Ez * Hx)
            const float sx = -ez * hy;
            const float sy = ez * hx;
            outFlux[k] += sx * ux + sy * uy;
        }
    }
}

float rickerPulse(int step, float f0, float t0, float dt) {
    const float t = static_cast<float>(step) * dt - t0;
    const float arg = static_cast<float>(M_PI) * f0 * t;
    const float a2 = arg * arg;
    return (1.0f - 2.0f * a2) * expf(-a2);
}

} // namespace fdtd
