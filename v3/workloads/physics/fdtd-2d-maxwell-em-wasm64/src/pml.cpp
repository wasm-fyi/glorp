#include "pml.hpp"
#include <math.h>

namespace fdtd {

// Roden & Gedney (2000) CPML polynomial grading for 12-cell absorbing layer
void initCpmlCoeffs(PmlCoeffs& c, float dt, float dx) {
    constexpr float m = 3.5f;
    constexpr float kappaMax = 5.0f;
    constexpr float alphaMax = 0.05f;
    // Optimal sigma_max for normalized units (eps0 = mu0 = eta0 = 1)
    const float sigmaMax = 0.8f * (m + 1.0f) / dx;

    for (int i = 0; i < PML_W; ++i) {
        // E-node distance inside PML: 0 at inner boundary, 1 at outer PEC wall
        float dE = static_cast<float>(PML_W - 1 - i) / static_cast<float>(PML_W);
        float sigE = sigmaMax * powf(dE, m);
        float kapE = 1.0f + (kappaMax - 1.0f) * powf(dE, m);
        float alpE = alphaMax * (1.0f - dE);

        float bE = expf(-(sigE / kapE + alpE) * dt);
        float denomE = sigE + kapE * alpE;
        c.b_e[i] = bE;
        c.inv_k_e[i] = 1.0f / kapE;
        c.c_e[i] = (denomE > 1e-12f) ? (sigE / (kapE * denomE)) * (bE - 1.0f) : 0.0f;

        // H-node staggered by +0.5 cell
        float dH = (static_cast<float>(PML_W - 1 - i) + 0.5f) / static_cast<float>(PML_W);
        if (dH > 1.0f) dH = 1.0f;
        float sigH = sigmaMax * powf(dH, m);
        float kapH = 1.0f + (kappaMax - 1.0f) * powf(dH, m);
        float alpH = alphaMax * (1.0f - dH);

        float bH = expf(-(sigH / kapH + alpH) * dt);
        float denomH = sigH + kapH * alpH;
        c.b_h[i] = bH;
        c.inv_k_h[i] = 1.0f / kapH;
        c.c_h[i] = (denomH > 1e-12f) ? (sigH / (kapH * denomH)) * (bH - 1.0f) : 0.0f;
    }
}

void updatePmlH(YeeGrid* g) {
    const float invDx = 1.0f / g->dx;

    // Top & bottom Y-PML strips for Hx (dEz/dy)
    for (int y = 0; y < PML_W; ++y) {
        const float b = g->pmlY.b_h[y];
        const float c = g->pmlY.c_h[y];
        const float invK = g->pmlY.inv_k_h[y];
        const int row = y * NX;
        for (int x = 0; x < NX - 1; ++x) {
            const int idx = row + x;
            const float dEzDy = (g->ez[idx + NX] - g->ez[idx]) * invDx;
            const float psi = b * g->psi_hxy[idx] + c * dEzDy;
            g->psi_hxy[idx] = psi;
            g->hx[idx] -= g->chxe[idx] * ((invK - 1.0f) * dEzDy + psi) * g->dx;
        }
    }
    for (int k = 0; k < PML_W; ++k) {
        const int y = NY - 1 - k;
        if (y >= NY - 1) continue;
        const float b = g->pmlY.b_h[k];
        const float c = g->pmlY.c_h[k];
        const float invK = g->pmlY.inv_k_h[k];
        const int row = y * NX;
        for (int x = 0; x < NX - 1; ++x) {
            const int idx = row + x;
            const float dEzDy = (g->ez[idx + NX] - g->ez[idx]) * invDx;
            const float psi = b * g->psi_hxy[idx] + c * dEzDy;
            g->psi_hxy[idx] = psi;
            g->hx[idx] -= g->chxe[idx] * ((invK - 1.0f) * dEzDy + psi) * g->dx;
        }
    }

    // Left & right X-PML strips for Hy (dEz/dx)
    for (int y = 0; y < NY - 1; ++y) {
        const int row = y * NX;
        for (int x = 0; x < PML_W; ++x) {
            const int idx = row + x;
            const float b = g->pmlX.b_h[x];
            const float c = g->pmlX.c_h[x];
            const float invK = g->pmlX.inv_k_h[x];
            const float dEzDx = (g->ez[idx + 1] - g->ez[idx]) * invDx;
            const float psi = b * g->psi_hyx[idx] + c * dEzDx;
            g->psi_hyx[idx] = psi;
            g->hy[idx] += g->chye[idx] * ((invK - 1.0f) * dEzDx + psi) * g->dx;
        }
        for (int k = 0; k < PML_W; ++k) {
            const int x = NX - 1 - k;
            if (x >= NX - 1) continue;
            const int idx = row + x;
            const float b = g->pmlX.b_h[k];
            const float c = g->pmlX.c_h[k];
            const float invK = g->pmlX.inv_k_h[k];
            const float dEzDx = (g->ez[idx + 1] - g->ez[idx]) * invDx;
            const float psi = b * g->psi_hyx[idx] + c * dEzDx;
            g->psi_hyx[idx] = psi;
            g->hy[idx] += g->chye[idx] * ((invK - 1.0f) * dEzDx + psi) * g->dx;
        }
    }
}

void updatePmlE(YeeGrid* g) {
    const float invDx = 1.0f / g->dx;

    // X-PML correction on Ez (dHy/dx)
    for (int y = 1; y < NY - 1; ++y) {
        const int row = y * NX;
        for (int x = 1; x < PML_W; ++x) {
            const int idx = row + x;
            const float b = g->pmlX.b_e[x];
            const float c = g->pmlX.c_e[x];
            const float invK = g->pmlX.inv_k_e[x];
            const float dHyDx = (g->hy[idx] - g->hy[idx - 1]) * invDx;
            const float psi = b * g->psi_ezx[idx] + c * dHyDx;
            g->psi_ezx[idx] = psi;
            g->ez[idx] += g->cezh[idx] * ((invK - 1.0f) * dHyDx + psi) * g->dx;
        }
        for (int k = 1; k < PML_W; ++k) {
            const int x = NX - 1 - k;
            const int idx = row + x;
            const float b = g->pmlX.b_e[k];
            const float c = g->pmlX.c_e[k];
            const float invK = g->pmlX.inv_k_e[k];
            const float dHyDx = (g->hy[idx] - g->hy[idx - 1]) * invDx;
            const float psi = b * g->psi_ezx[idx] + c * dHyDx;
            g->psi_ezx[idx] = psi;
            g->ez[idx] += g->cezh[idx] * ((invK - 1.0f) * dHyDx + psi) * g->dx;
        }
    }

    // Y-PML correction on Ez (-dHx/dy)
    for (int y = 1; y < PML_W; ++y) {
        const float b = g->pmlY.b_e[y];
        const float c = g->pmlY.c_e[y];
        const float invK = g->pmlY.inv_k_e[y];
        const int row = y * NX;
        for (int x = 1; x < NX - 1; ++x) {
            const int idx = row + x;
            const float dHxDy = (g->hx[idx] - g->hx[idx - NX]) * invDx;
            const float psi = b * g->psi_ezy[idx] + c * dHxDy;
            g->psi_ezy[idx] = psi;
            g->ez[idx] -= g->cezh[idx] * ((invK - 1.0f) * dHxDy + psi) * g->dx;
        }
    }
    for (int k = 1; k < PML_W; ++k) {
        const int y = NY - 1 - k;
        const float b = g->pmlY.b_e[k];
        const float c = g->pmlY.c_e[k];
        const float invK = g->pmlY.inv_k_e[k];
        const int row = y * NX;
        for (int x = 1; x < NX - 1; ++x) {
            const int idx = row + x;
            const float dHxDy = (g->hx[idx] - g->hx[idx - NX]) * invDx;
            const float psi = b * g->psi_ezy[idx] + c * dHxDy;
            g->psi_ezy[idx] = psi;
            g->ez[idx] -= g->cezh[idx] * ((invK - 1.0f) * dHxDy + psi) * g->dx;
        }
    }
}

} // namespace fdtd
