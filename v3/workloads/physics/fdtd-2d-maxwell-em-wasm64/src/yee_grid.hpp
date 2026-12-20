#pragma once
#include <stdint.h>
#include <stddef.h>

namespace fdtd {

constexpr int NX = 160;
constexpr int NY = 144;
constexpr int CELLS = NX * NY;
constexpr int PML_W = 12;
constexpr float COURANT = 0.62f;

struct PmlCoeffs {
    float b_e[PML_W];
    float c_e[PML_W];
    float inv_k_e[PML_W];
    float b_h[PML_W];
    float c_h[PML_W];
    float inv_k_h[PML_W];
};

struct YeeGrid {
    // Electromagnetic fields (TMz polarization: Ez, Hx, Hy)
    float* ez;
    float* hx;
    float* hy;

    // Material update coefficients
    float* ceze;
    float* cezh;
    float* chxh;
    float* chxe;
    float* chyh;
    float* chye;
    uint8_t* pecMask; // 1 if PEC metal cell (Ez forced 0), 0 otherwise

    // Split CPML auxiliary memory variables
    float* psi_ezx;
    float* psi_ezy;
    float* psi_hxy;
    float* psi_hyx;

    PmlCoeffs pmlX;
    PmlCoeffs pmlY;

    float courant;
    float dt;
    float dx;
};

YeeGrid* createGrid();
void resetGridFields(YeeGrid* g);
void setDielectricCell(YeeGrid* g, int x, int y, float epsR, float sigma = 0.0f);
void setPecCell(YeeGrid* g, int x, int y);
void stepFdtd(YeeGrid* g, int srcX, int srcY, float srcJz);
double computeDomainEnergy(const YeeGrid* g);

} // namespace fdtd
