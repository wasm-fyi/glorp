#include "swizzle_opt.h"

#define MAX_VREGS 16

static void init_input_map(LaneMap* m, uint8_t vreg) {
    for (int i = 0; i < 16; ++i) {
        m->kind[i] = LANE_INPUT;
        m->vreg[i] = vreg;
        m->lane[i] = (uint8_t)i;
    }
}

static void compose_swizzle(const LaneMap* src, const uint8_t idx[16], LaneMap* dst) {
    for (int i = 0; i < 16; ++i) {
        uint8_t k = idx[i];
        if (k >= 16) {
            dst->kind[i] = LANE_ZERO;
            dst->vreg[i] = 0;
            dst->lane[i] = 0;
        } else {
            dst->kind[i] = src->kind[k];
            dst->vreg[i] = src->vreg[k];
            dst->lane[i] = src->lane[k];
        }
    }
}

static void compose_shuffle(const LaneMap* a, const LaneMap* b, const uint8_t mask[16], LaneMap* dst) {
    for (int i = 0; i < 16; ++i) {
        uint8_t k = mask[i];
        if (k < 16) {
            dst->kind[i] = a->kind[k];
            dst->vreg[i] = a->vreg[k];
            dst->lane[i] = a->lane[k];
        } else if (k < 32) {
            uint8_t bk = (uint8_t)(k - 16);
            dst->kind[i] = b->kind[bk];
            dst->vreg[i] = b->vreg[bk];
            dst->lane[i] = b->lane[bk];
        } else {
            dst->kind[i] = LANE_ZERO;
            dst->vreg[i] = 0;
            dst->lane[i] = 0;
        }
    }
}

void canonicalize_swizzle_chain(const VInstr* prog, uint32_t count, uint8_t target_vreg, CanonResult* out) {
    LaneMap maps[MAX_VREGS] = {0};
    uint32_t op_count = 0;
    bool has_signext = false;
    uint8_t signext_src = 0;

    for (uint32_t i = 0; i < count; ++i) {
        const VInstr* ins = &prog[i];
        if (ins->kind == VOP_INPUT) {
            init_input_map(&maps[ins->dst], ins->src0);
        } else if (ins->kind == VOP_SWIZZLE) {
            compose_swizzle(&maps[ins->src0], ins->mask, &maps[ins->dst]);
            op_count++;
        } else if (ins->kind == VOP_SHUFFLE) {
            compose_shuffle(&maps[ins->src0], &maps[ins->src1], ins->mask, &maps[ins->dst]);
            op_count++;
        } else if (ins->kind == VOP_SIGNEXT_LOW) {
            // Track sign-extend as terminal if it's the target
            if (ins->dst == target_vreg && i == count - 1) {
                has_signext = true;
                signext_src = ins->src0;
            }
            op_count++;
        }
    }

    out->original_ops = op_count;
    if (has_signext) {
        // Canonicalize the input feeding signext_low
        CanonResult sub = {0};
        canonicalize_swizzle_chain(prog, count - 1, signext_src, &sub);
        *out = sub;
        if (sub.pattern == PAT_IDENTITY) {
            out->pattern = PAT_SIGNEXT_LOW;
            out->original_ops = op_count;
            out->canonical_ops = 1;
            return;
        }
        out->original_ops = op_count;
        return;
    }

    const LaneMap* tm = &maps[target_vreg];

    // 1. Check all-zero
    bool all_zero = true;
    for (int i = 0; i < 16; ++i) {
        if (tm->kind[i] != LANE_ZERO) { all_zero = false; break; }
    }
    if (all_zero) {
        out->pattern = PAT_ZERO;
        out->canonical_ops = 0;
        return;
    }

    // Collect distinct source vregs
    int distinct = 0;
    uint8_t v0 = 0xFF, v1 = 0xFF;
    bool any_zero = false;
    for (int i = 0; i < 16; ++i) {
        if (tm->kind[i] == LANE_ZERO) {
            any_zero = true;
            continue;
        }
        uint8_t v = tm->vreg[i];
        if (v != v0 && v != v1) {
            if (distinct == 0) { v0 = v; distinct = 1; }
            else if (distinct == 1) { v1 = v; distinct = 2; }
            else { distinct = 3; }
        }
    }

    if (distinct == 1) {
        out->primary_vreg = v0;
        out->secondary_vreg = v0;

        // 2. Check identity [0..15]
        if (!any_zero) {
            bool is_id = true;
            for (int i = 0; i < 16; ++i) {
                if (tm->lane[i] != (uint8_t)i) { is_id = false; break; }
            }
            if (is_id) {
                out->pattern = PAT_IDENTITY;
                out->canonical_ops = 0;
                return;
            }

            // 3. Check splat [k, k, ..., k]
            bool is_splat = true;
            uint8_t k0 = tm->lane[0];
            for (int i = 1; i < 16; ++i) {
                if (tm->lane[i] != k0) { is_splat = false; break; }
            }
            if (is_splat) {
                out->pattern = PAT_SPLAT;
                out->splat_lane = k0;
                out->canonical_ops = 1;
                return;
            }
        }

        // 4. Single-step i8x16.swizzle (out-of-range index 255 zeros lane!)
        out->pattern = PAT_SINGLE_SWIZZLE;
        for (int i = 0; i < 16; ++i) {
            out->canon_mask[i] = (tm->kind[i] == LANE_ZERO) ? 0x80 : tm->lane[i];
        }
        out->canonical_ops = 1;
        return;
    }

    // 5. Two-source shuffle (with zero lanes routed through a zeroed input if needed, or mask 0..31)
    out->pattern = PAT_GENERAL_SHUFFLE;
    out->primary_vreg = (v0 == 0xFF) ? 0 : v0;
    out->secondary_vreg = (v1 == 0xFF) ? out->primary_vreg : v1;
    for (int i = 0; i < 16; ++i) {
        if (tm->kind[i] == LANE_ZERO) {
            out->canon_mask[i] = 0;
        } else if (tm->vreg[i] == out->primary_vreg) {
            out->canon_mask[i] = tm->lane[i];
        } else {
            out->canon_mask[i] = (uint8_t)(16 + tm->lane[i]);
        }
    }
    out->canonical_ops = 1;
}

v128_t exec_vprog_simd(const VInstr* prog, uint32_t count, const v128_t* inputs, uint8_t target_vreg) {
    v128_t regs[MAX_VREGS];
    for (int i = 0; i < MAX_VREGS; ++i) regs[i] = wasm_i8x16_splat(0);
    for (uint32_t i = 0; i < count; ++i) {
        const VInstr* ins = &prog[i];
        switch (ins->kind) {
            case VOP_INPUT:
                regs[ins->dst] = inputs[ins->src0];
                break;
            case VOP_SWIZZLE: {
                v128_t m = wasm_v128_load(ins->mask);
                regs[ins->dst] = wasm_i8x16_swizzle(regs[ins->src0], m);
                break;
            }
            case VOP_SHUFFLE: {
                v128_t m = wasm_v128_load(ins->mask);
                v128_t m_hi = wasm_i8x16_sub(m, wasm_i8x16_splat(16));
                regs[ins->dst] = wasm_v128_or(
                    wasm_i8x16_swizzle(regs[ins->src0], m),
                    wasm_i8x16_swizzle(regs[ins->src1], m_hi));
                break;
            }
            case VOP_SIGNEXT_LOW:
                regs[ins->dst] = wasm_i16x8_extend_low_i8x16(regs[ins->src0]);
                break;
        }
    }
    return regs[target_vreg];
}

v128_t exec_canon_simd(const CanonResult* cr, const v128_t* inputs) {
    switch (cr->pattern) {
        case PAT_ZERO:
            return wasm_i8x16_splat(0);
        case PAT_IDENTITY:
            return inputs[cr->primary_vreg];
        case PAT_SPLAT: {
            uint8_t lane = cr->splat_lane;
            uint8_t idx[16];
            for (int i = 0; i < 16; ++i) idx[i] = lane;
            return wasm_i8x16_swizzle(inputs[cr->primary_vreg], wasm_v128_load(idx));
        }
        case PAT_SINGLE_SWIZZLE: {
            v128_t m = wasm_v128_load(cr->canon_mask);
            return wasm_i8x16_swizzle(inputs[cr->primary_vreg], m);
        }
        case PAT_SIGNEXT_LOW:
            return wasm_i16x8_extend_low_i8x16(inputs[cr->primary_vreg]);
        case PAT_GENERAL_SHUFFLE: {
            v128_t m = wasm_v128_load(cr->canon_mask);
            v128_t m_hi = wasm_i8x16_sub(m, wasm_i8x16_splat(16));
            return wasm_v128_or(
                wasm_i8x16_swizzle(inputs[cr->primary_vreg], m),
                wasm_i8x16_swizzle(inputs[cr->secondary_vreg], m_hi));
        }
    }
    return wasm_i8x16_splat(0);
}
