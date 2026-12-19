#ifndef WGSL_IR_H
#define WGSL_IR_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int64_t lo;
    int64_t hi;
} Interval;

typedef struct {
    int32_t c_gx;
    int32_t c_gy;
    int32_t c_lx;
    int32_t c_ly;
    int32_t c_wx;
    int32_t c_wy;
    int32_t c_loop;
    int32_t offset;
} AffineSubscript;

typedef enum {
    GUARD_NONE = 0,
    GUARD_GX_LT_W = 1,
    GUARD_GY_LT_H = 2,
    GUARD_BOTH_LT = 3,
    GUARD_HALO_1 = 4,
} GuardKind;

typedef struct {
    uint32_t buf_id;
    uint32_t buf_len;
    AffineSubscript sub;
    GuardKind guard;
    bool has_loop;
    int32_t loop_lo;
    int32_t loop_hi; /* exclusive upper bound */
    bool clamped;
    bool elided;
} BufferAccess;

typedef struct {
    uint32_t wg_x, wg_y;
    uint32_t disp_x, disp_y;
    uint32_t logical_w, logical_h;
    BufferAccess accesses[24];
    uint32_t n_accesses;
} WgslKernel;

Interval iv_make(int64_t lo, int64_t hi);
Interval iv_add(Interval a, Interval b);
Interval iv_scale(Interval a, int64_t k);
Interval iv_clamp_max(Interval a, int64_t upper_inc);
Interval iv_clamp_min(Interval a, int64_t lower_inc);

uint32_t build_wgsl_kernels(WgslKernel* out_kernels, uint32_t max_k);
uint32_t run_bounds_elision_pass(WgslKernel* k, uint32_t proof_base_idx);

__attribute__((import_module("wgsl_mm"), import_name("mm_reset")))
void mm_reset(void);

__attribute__((import_module("wgsl_mm"), import_name("mm_record_proof")))
void mm_record_proof(uint32_t idx, int32_t lo, int32_t hi, int32_t buf_len, int32_t elided);

__attribute__((import_module("wgsl_mm"), import_name("mm_verify_all")))
uint64_t mm_verify_all(uint32_t count);

#endif
