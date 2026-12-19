#ifndef STOKES_TYPES_HPP
#define STOKES_TYPES_HPP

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

extern "C" {
__attribute__((import_module("stokes_slabs"), import_name("slab_reset")))
void slab_reset(void);

__attribute__((import_module("stokes_slabs"), import_name("geom_upload")))
void geom_upload(uint32_t dst_off, const void *src_m0, uint32_t len);

__attribute__((import_module("stokes_slabs"), import_name("geom_fetch")))
void geom_fetch(void *dst_m0, uint32_t src_off, uint32_t len);

__attribute__((import_module("stokes_slabs"), import_name("geom_read_f32")))
float geom_read_f32(uint32_t byte_off);

__attribute__((import_module("stokes_slabs"), import_name("hist_upload")))
void hist_upload(uint32_t dst_off, const void *src_m0, uint32_t len);

__attribute__((import_module("stokes_slabs"), import_name("hist_fetch")))
void hist_fetch(void *dst_m0, uint32_t src_off, uint32_t len);

__attribute__((import_module("stokes_slabs"), import_name("slabs_digest")))
uint64_t slabs_digest(void);
}

static constexpr int NX = 64;
static constexpr int NY = 48;
static constexpr int NCELLS = NX * NY;
static constexpr int NU = (NX + 1) * NY;
static constexpr int NV = NX * (NY + 1);

static constexpr float DX = 1.0f / (float)NX;
static constexpr float DY = 1.0f / (float)NX;
static constexpr float MU_VISC = 1.0f;

// Multi-memory slab offsets in $slab_geom (256 KiB)
static constexpr uint32_t GEOM_POROSITY_OFF = 0u;             // NCELLS * 4 = 12288 B
static constexpr uint32_t GEOM_ZETA_OFF     = 16384u;         // NCELLS * 4 = 12288 B
static constexpr uint32_t GEOM_U_MASK_OFF   = 32768u;         // NU * 4 = 12480 B
static constexpr uint32_t GEOM_V_MASK_OFF   = 49152u;         // NV * 4 = 12544 B

// Multi-memory slab offsets in $slab_hist (256 KiB)
static constexpr uint32_t HIST_PHASE1_U_OFF = 0u;             // 12480 B
static constexpr uint32_t HIST_PHASE1_V_OFF = 16384u;         // 12544 B
static constexpr uint32_t HIST_PHASE1_P_OFF = 32768u;         // 12288 B
static constexpr uint32_t HIST_PHASE2_U_OFF = 49152u;         // 12480 B
static constexpr uint32_t HIST_PHASE2_V_OFF = 65536u;         // 12544 B
static constexpr uint32_t HIST_PHASE2_P_OFF = 81920u;         // 12288 B
static constexpr uint32_t HIST_DROPLET_OFF  = 98304u;         // droplet log

struct StokesGrid {
    float u[NU];
    float v[NV];
    float p[NCELLS];
    float div[NCELLS];
    float fx[NU];
    float fy[NV];
    float u_rhs[NU];
    float v_rhs[NV];
    uint8_t fluid[NCELLS];
    uint8_t u_free[NU];
    uint8_t v_free[NV];
    float porosity[NCELLS];
    float zeta[NCELLS];
    float u_mask_f[NU];
    float v_mask_f[NV];
};

static constexpr int NUM_DROPLETS = 64;

struct Droplet {
    float x;
    float y;
    float radius;
    float dep_pol; // dielectrophoretic polarizability (+1 target, -0.4 background)
    int species;   // 1 = target, 0 = carrier
    int outlet;    // 1 = upper sorted, -1 = lower waste, 0 = in-channel
};

struct DropletStats {
    int target_upper;
    int target_lower;
    int carrier_upper;
    int carrier_lower;
    float mixing_index;
    float mean_speed;
};

void build_microfluidic_tjunction(StokesGrid *g);
void configure_sorting_phase(StokesGrid *g, int phase);
void solve_stokes_uzawa(StokesGrid *g, int outer_iters, int inner_sweeps, float omega_uzawa);
void snapshot_phase_to_slab(const StokesGrid *g, int phase);
void advect_and_sort_droplets(StokesGrid *g, Droplet *drops, DropletStats *stats);

#endif
