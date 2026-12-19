#ifndef UPRES_TYPES_HPP
#define UPRES_TYPES_HPP

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include "glorp_shim.h"

namespace upres {

// Coarse smoke grid: 20 x 24 x 20 = 9,600 cells
// Fine upres grid (2x): 40 x 48 x 40 = 76,800 cells
constexpr int CNX = 20;
constexpr int CNY = 24;
constexpr int CNZ = 20;
constexpr int CCELLS = CNX * CNY * CNZ;

constexpr int FNX = 40;
constexpr int FNY = 48;
constexpr int FNZ = 40;
constexpr int FCELLS = FNX * FNY * FNZ;

inline int cidx(int x, int y, int z) {
    return (z * CNY + y) * CNX + x;
}

inline int fidx(int x, int y, int z) {
    return (z * FNY + y) * FNX + x;
}

struct CoarseGrid {
    float* u;
    float* v;
    float* w;
    float* u_tmp;
    float* v_tmp;
    float* w_tmp;
    float* dens;
    float* dens_tmp;
    float* temp;
    float* temp_tmp;
    float* div;
    float* p;
    float* vort_x;
    float* vort_y;
    float* vort_z;
    float* vort_mag;
    // Wavelet high-pass velocity decomposition & band energy
    float* lp_u;
    float* lp_v;
    float* lp_w;
    float* hp_u;
    float* hp_v;
    float* hp_w;
    float* band_energy;

    void allocate();
    void init_plume();
    void step(float dt, int step_idx);
};

struct FineGrid {
    float* dens;
    float* dens_tmp;
    float* turb_u;
    float* turb_v;
    float* turb_w;
    uint8_t* active_mask;

    void allocate();
    void init_from_coarse(const CoarseGrid& cg);
    void compute_wavelet_and_curl(CoarseGrid& cg, float time_t);
    void advect_fine_density(const CoarseGrid& cg, float dt);
};

// Wasm 3.0 branch-hinted + exception-guarded helpers in src/branch_ops.wat
extern "C" {
    void upres_branch_filter_band(const float* band_e, const float* dens,
                                  uint8_t* active_mask, int n, float threshold);
    float upres_clamp_energy_accum(const float* fine_dens, const float* band_e,
                                   int fnx, int fny, int fnz, int cnx, int cny, int cnz);
}

} // namespace upres

#endif
