#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>

typedef enum {
    LANE_ZERO = 0,
    LANE_INPUT = 1,
} LaneKind;

typedef struct {
    uint8_t kind[16];
    uint8_t vreg[16];
    uint8_t lane[16];
} LaneMap;

typedef enum {
    VOP_INPUT = 0,
    VOP_SWIZZLE,
    VOP_SHUFFLE,
    VOP_SIGNEXT_LOW,
} VOpKind;

typedef struct {
    VOpKind kind;
    uint8_t dst;
    uint8_t src0;
    uint8_t src1;
    uint8_t mask[16];
} VInstr;

typedef enum {
    PAT_GENERAL_SHUFFLE = 0,
    PAT_ZERO,
    PAT_IDENTITY,
    PAT_SPLAT,
    PAT_SINGLE_SWIZZLE,
    PAT_SIGNEXT_LOW,
} CanonPattern;

typedef struct {
    CanonPattern pattern;
    uint8_t primary_vreg;
    uint8_t secondary_vreg;
    uint8_t splat_lane;
    uint8_t canon_mask[16];
    uint32_t original_ops;
    uint32_t canonical_ops;
} CanonResult;

void canonicalize_swizzle_chain(const VInstr* prog, uint32_t count, uint8_t target_vreg, CanonResult* out);
v128_t exec_vprog_simd(const VInstr* prog, uint32_t count, const v128_t* inputs, uint8_t target_vreg);
v128_t exec_canon_simd(const CanonResult* cr, const v128_t* inputs);
