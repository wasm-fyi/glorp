#include "yee_grid.hpp"
#include "pml.hpp"
#include "glorp_shim.h"
#include <string.h>
#include <wasm_simd128.h>

namespace fdtd {

static float* allocField() {
    float* p = static_cast<float*>(glorp_malloc(static_cast<size_t>(CELLS) * sizeof(float)));
    memset(p, 0, static_cast<size_t>(CELLS) * sizeof(float));
    return p;
}

YeeGrid* createGrid() {
    YeeGrid* g = static_cast<YeeGrid*>(glorp_malloc(sizeof(YeeGrid)));
    g->ez = allocField();
    g->hx = allocField();
    g->hy = allocField();

    g->ceze = allocField();
    g->cezh = allocField();
    g->chxh = allocField();
    g->chxe = allocField();
    g->chyh = allocField();
    g->chye = allocField();
    g->pecMask = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(CELLS)));

    g->psi_ezx = allocField();
    g->psi_ezy = allocField();
    g->psi_hxy = allocField();
    g->psi_hyx = allocField();

    g->courant = COURANT;
    g->dx = 1.0f;
    g->dt = COURANT * g->dx;

    initCpmlCoeffs(g->pmlX, g->dt, g->dx);
    initCpmlCoeffs(g->pmlY, g->dt, g->dx);
    resetGridFields(g);
    return g;
}

void resetGridFields(YeeGrid* g) {
    const size_t bytes = static_cast<size_t>(CELLS) * sizeof(float);
    memset(g->ez, 0, bytes);
    memset(g->hx, 0, bytes);
    memset(g->hy, 0, bytes);
    memset(g->psi_ezx, 0, bytes);
    memset(g->psi_ezy, 0, bytes);
    memset(g->psi_hxy, 0, bytes);
    memset(g->psi_hyx, 0, bytes);
    memset(g->pecMask, 0, static_cast<size_t>(CELLS));

    const float c = g->courant;
    for (int i = 0; i < CELLS; ++i) {
        g->ceze[i] = 1.0f;
        g->cezh[i] = c;
        g->chxh[i] = 1.0f;
        g->chxe[i] = c;
        g->chyh[i] = 1.0f;
        g->chye[i] = c;
    }
}

void setDielectricCell(YeeGrid* g, int x, int y, float epsR, float sigma) {
    if (x < 0 || x >= NX || y < 0 || y >= NY) return;
    const int idx = y * NX + x;
    const float halfLoss = 0.5f * sigma * g->dt / epsR;
    g->ceze[idx] = (1.0f - halfLoss) / (1.0f + halfLoss);
    g->cezh[idx] = (g->courant / epsR) / (1.0f + halfLoss);
}

void setPecCell(YeeGrid* g, int x, int y) {
    if (x < 0 || x >= NX || y < 0 || y >= NY) return;
    const int idx = y * NX + x;
    g->pecMask[idx] = 1;
    g->ceze[idx] = 0.0f;
    g->cezh[idx] = 0.0f;
    g->ez[idx] = 0.0f;
}

void stepFdtd(YeeGrid* g, int srcX, int srcY, float srcJz) {
    float* ez = g->ez;
    float* hx = g->hx;
    float* hy = g->hy;
    const float* chxh = g->chxh;
    const float* chxe = g->chxe;
    const float* chyh = g->chyh;
    const float* chye = g->chye;
    const float* ceze = g->ceze;
    const float* cezh = g->cezh;

    // 1. Update Hx & Hy staggered magnetic fields using SIMD128 (4 cells per iter)
    for (int y = 0; y < NY - 1; ++y) {
        const int row = y * NX;
        int x = 0;
        for (; x + 4 <= NX - 1; x += 4) {
            const int idx = row + x;
            v128_t ez0  = wasm_v128_load(&ez[idx]);
            v128_t ezUp = wasm_v128_load(&ez[idx + NX]);
            v128_t ezRt = wasm_v128_load(&ez[idx + 1]);

            v128_t dEzDy = wasm_f32x4_sub(ezUp, ez0);
            v128_t dEzDx = wasm_f32x4_sub(ezRt, ez0);

            v128_t hxV = wasm_f32x4_sub(
                wasm_f32x4_mul(wasm_v128_load(&chxh[idx]), wasm_v128_load(&hx[idx])),
                wasm_f32x4_mul(wasm_v128_load(&chxe[idx]), dEzDy)
            );
            v128_t hyV = wasm_f32x4_add(
                wasm_f32x4_mul(wasm_v128_load(&chyh[idx]), wasm_v128_load(&hy[idx])),
                wasm_f32x4_mul(wasm_v128_load(&chye[idx]), dEzDx)
            );
            wasm_v128_store(&hx[idx], hxV);
            wasm_v128_store(&hy[idx], hyV);
        }
        for (; x < NX - 1; ++x) {
            const int idx = row + x;
            hx[idx] = chxh[idx] * hx[idx] - chxe[idx] * (ez[idx + NX] - ez[idx]);
            hy[idx] = chyh[idx] * hy[idx] + chye[idx] * (ez[idx + 1] - ez[idx]);
        }
    }

    updatePmlH(g);

    // 2. Update Ez electric field using SIMD128 curl(H)
    for (int y = 1; y < NY - 1; ++y) {
        const int row = y * NX;
        int x = 1;
        for (; x + 4 <= NX - 1; x += 4) {
            const int idx = row + x;
            v128_t hy0   = wasm_v128_load(&hy[idx]);
            v128_t hyLft = wasm_v128_load(&hy[idx - 1]);
            v128_t hx0   = wasm_v128_load(&hx[idx]);
            v128_t hxDn  = wasm_v128_load(&hx[idx - NX]);

            v128_t curlH = wasm_f32x4_sub(
                wasm_f32x4_sub(hy0, hyLft),
                wasm_f32x4_sub(hx0, hxDn)
            );
            v128_t ezV = wasm_f32x4_add(
                wasm_f32x4_mul(wasm_v128_load(&ceze[idx]), wasm_v128_load(&ez[idx])),
                wasm_f32x4_mul(wasm_v128_load(&cezh[idx]), curlH)
            );
            wasm_v128_store(&ez[idx], ezV);
        }
        for (; x < NX - 1; ++x) {
            const int idx = row + x;
            const float curlH = (hy[idx] - hy[idx - 1]) - (hx[idx] - hx[idx - NX]);
            ez[idx] = ceze[idx] * ez[idx] + cezh[idx] * curlH;
        }
    }

    updatePmlE(g);

    // Soft electric current dipole injection
    if (srcX > 0 && srcX < NX - 1 && srcY > 0 && srcY < NY - 1) {
        ez[srcY * NX + srcX] += srcJz;
    }

    // Enforce PEC boundary walls (outer frame + metallic waveguide plates)
    for (int i = 0; i < CELLS; ++i) {
        if (g->pecMask[i]) ez[i] = 0.0f;
    }
    for (int x = 0; x < NX; ++x) {
        ez[x] = 0.0f;
        ez[(NY - 1) * NX + x] = 0.0f;
    }
    for (int y = 0; y < NY; ++y) {
        ez[y * NX] = 0.0f;
        ez[y * NX + (NX - 1)] = 0.0f;
    }
}

double computeDomainEnergy(const YeeGrid* g) {
    double sum = 0.0;
    for (int y = PML_W; y < NY - PML_W; ++y) {
        const int row = y * NX;
        for (int x = PML_W; x < NX - PML_W; ++x) {
            const int idx = row + x;
            const double e = static_cast<double>(g->ez[idx]);
            const double hx = static_cast<double>(g->hx[idx]);
            const double hy = static_cast<double>(g->hy[idx]);
            sum += e * e + hx * hx + hy * hy;
        }
    }
    return sum;
}

} // namespace fdtd
