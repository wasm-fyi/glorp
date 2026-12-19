#ifndef VOF_TYPES_HPP
#define VOF_TYPES_HPP

#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

extern "C" {
#define XXH_INLINE_ALL 0
#include "xxhash.h"
}

void *operator new(size_t s);
void *operator new[](size_t s);
void operator delete(void *p) noexcept;
void operator delete[](void *p) noexcept;
void operator delete(void *p, size_t) noexcept;
void operator delete[](void *p, size_t) noexcept;

static constexpr int N = 96;
static constexpr int NCELLS = N * N;

struct CellPlane {
    double nx;
    double ny;
    double alpha;
};

struct VofGrid {
    double c[NCELLS];
    double c_tmp[NCELLS];
    double c_init[NCELLS];
    double u[(N + 1) * N];
    double v[N * (N + 1)];
    double flux_x[(N + 1) * N];
    double flux_y[N * (N + 1)];
    CellPlane planes[NCELLS];
};

struct VofDiagnostics {
    double initial_mass;
    double final_mass;
    double mass_rel_err;
    double l1_shape_err;
    double max_c;
    double min_c;
};

void reconstruct_plic_elvira(VofGrid *g);
double plic_subcell_area(double nx, double ny, double alpha, double x0, double x1, double y0, double y1);
void advect_plic_strang(VofGrid *g, double dt, int step);
void run_rider_kothe_vortex(VofGrid *g, VofDiagnostics *diag);
void run_zalesak_disk(VofGrid *g, VofDiagnostics *diag);

#endif
