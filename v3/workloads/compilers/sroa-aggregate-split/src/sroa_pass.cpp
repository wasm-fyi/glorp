#include "sroa_ir.hpp"
#include <string.h>

namespace sroa {

static Insn mk_const(int32_t v) {
    Insn i{}; i.op = OP_CONST; i.imm = v; return i;
}
static Insn mk_bin(Op op, uint16_t l, uint16_t r) {
    Insn i{}; i.op = op; i.lhs = l; i.rhs = r; return i;
}
static Insn mk_snew2(uint16_t f0, uint16_t f1) {
    Insn i{}; i.op = OP_STRUCT_NEW; i.nfields = 2; i.fields[0] = f0; i.fields[1] = f1; return i;
}
static Insn mk_snew3(uint16_t f0, uint16_t f1, uint16_t f2) {
    Insn i{}; i.op = OP_STRUCT_NEW; i.nfields = 3; i.fields[0] = f0; i.fields[1] = f1; i.fields[2] = f2; return i;
}
static Insn mk_snew4(uint16_t f0, uint16_t f1, uint16_t f2, uint16_t f3) {
    Insn i{}; i.op = OP_STRUCT_NEW; i.nfields = 4;
    i.fields[0] = f0; i.fields[1] = f1; i.fields[2] = f2; i.fields[3] = f3;
    return i;
}
static Insn mk_sget(uint16_t obj, uint8_t fi) {
    Insn i{}; i.op = OP_STRUCT_GET; i.lhs = obj; i.field_idx = fi; return i;
}
static Insn mk_sset(uint16_t obj, uint8_t fi, uint16_t val) {
    Insn i{}; i.op = OP_STRUCT_SET; i.lhs = obj; i.rhs = val; i.field_idx = fi; return i;
}
static Insn mk_phi(uint16_t cond, uint16_t a, uint16_t b) {
    Insn i{}; i.op = OP_PHI_SELECT; i.aux = cond; i.lhs = a; i.rhs = b; return i;
}
static Insn mk_sink(uint16_t v) {
    Insn i{}; i.op = OP_SINK_SCALAR; i.lhs = v; return i;
}
static Insn mk_escape(uint16_t obj) {
    Insn i{}; i.op = OP_ESCAPE_RET; i.lhs = obj; return i;
}

void build_sroa_suite(FunctionIR *funcs, uint32_t &out_count) {
    out_count = 0;

    // Func 0: Non-escaping Complex(re, im) multiplication -> full SROA elimination
    {
        FunctionIR f{};
        f.tag = 0xC091;
        uint16_t c3 = f.emit(mk_const(3));
        uint16_t c4 = f.emit(mk_const(4));
        uint16_t c5 = f.emit(mk_const(5));
        uint16_t c7 = f.emit(mk_const(7));
        uint16_t z1 = f.emit(mk_snew2(c3, c4));
        uint16_t z2 = f.emit(mk_snew2(c5, c7));
        uint16_t r1 = f.emit(mk_sget(z1, 0));
        uint16_t i1 = f.emit(mk_sget(z1, 1));
        uint16_t r2 = f.emit(mk_sget(z2, 0));
        uint16_t i2 = f.emit(mk_sget(z2, 1));
        uint16_t p1 = f.emit(mk_bin(OP_MUL, r1, r2));
        uint16_t p2 = f.emit(mk_bin(OP_MUL, i1, i2));
        uint16_t re = f.emit(mk_bin(OP_ADD, p1, p2));
        uint16_t p3 = f.emit(mk_bin(OP_MUL, r1, i2));
        uint16_t p4 = f.emit(mk_bin(OP_MUL, i1, r2));
        uint16_t im = f.emit(mk_bin(OP_ADD, p3, p4));
        uint16_t z3 = f.emit(mk_snew2(re, im));
        uint16_t out_re = f.emit(mk_sget(z3, 0));
        uint16_t out_im = f.emit(mk_sget(z3, 1));
        f.emit(mk_sink(out_re));
        f.emit(mk_sink(out_im));
        funcs[out_count++] = f;
    }

    // Func 1: Mutable STRUCT_SET state accumulator + dead field pruning (field 2 never read!)
    {
        FunctionIR f{};
        f.tag = 0x5E72;
        uint16_t c10 = f.emit(mk_const(10));
        uint16_t c20 = f.emit(mk_const(20));
        uint16_t c99 = f.emit(mk_const(99));
        uint16_t st = f.emit(mk_snew3(c10, c20, c99)); // field 2 never read!
        uint16_t x0 = f.emit(mk_sget(st, 0));
        uint16_t y0 = f.emit(mk_sget(st, 1));
        uint16_t nx = f.emit(mk_bin(OP_ADD, x0, y0));
        f.emit(mk_sset(st, 0, nx));
        uint16_t c7 = f.emit(mk_const(7));
        uint16_t ny = f.emit(mk_bin(OP_MUL, y0, c7));
        f.emit(mk_sset(st, 1, ny));
        f.emit(mk_sset(st, 2, c7)); // dead write!
        uint16_t fx = f.emit(mk_sget(st, 0));
        uint16_t fy = f.emit(mk_sget(st, 1));
        f.emit(mk_sink(fx));
        f.emit(mk_sink(fy));
        funcs[out_count++] = f;
    }

    // Func 2: Nested struct-of-struct (Rect{Point min, Point max}) -> iterated SROA!
    {
        FunctionIR f{};
        f.tag = 0x8EC3;
        uint16_t x0 = f.emit(mk_const(2));
        uint16_t y0 = f.emit(mk_const(5));
        uint16_t x1 = f.emit(mk_const(18));
        uint16_t y1 = f.emit(mk_const(27));
        uint16_t pmin = f.emit(mk_snew2(x0, y0));
        uint16_t pmax = f.emit(mk_snew2(x1, y1));
        uint16_t rect = f.emit(mk_snew2(pmin, pmax));
        uint16_t g0 = f.emit(mk_sget(rect, 0));
        uint16_t g1 = f.emit(mk_sget(rect, 1));
        uint16_t rx0 = f.emit(mk_sget(g0, 0));
        uint16_t ry0 = f.emit(mk_sget(g0, 1));
        uint16_t rx1 = f.emit(mk_sget(g1, 0));
        uint16_t ry1 = f.emit(mk_sget(g1, 1));
        uint16_t dx = f.emit(mk_bin(OP_ADD, rx1, rx0));
        uint16_t dy = f.emit(mk_bin(OP_MUL, ry1, ry0));
        f.emit(mk_sink(dx));
        f.emit(mk_sink(dy));
        funcs[out_count++] = f;
    }

    // Func 3: Non-escaping PHI_SELECT aggregate diamond split into scalar selects
    {
        FunctionIR f{};
        f.tag = 0x9F14;
        uint16_t cond = f.emit(mk_const(1));
        uint16_t a0 = f.emit(mk_const(11));
        uint16_t a1 = f.emit(mk_const(22));
        uint16_t b0 = f.emit(mk_const(33));
        uint16_t b1 = f.emit(mk_const(44));
        uint16_t s1 = f.emit(mk_snew2(a0, a1));
        uint16_t s2 = f.emit(mk_snew2(b0, b1));
        uint16_t phi = f.emit(mk_phi(cond, s1, s2));
        uint16_t p0 = f.emit(mk_sget(phi, 0));
        uint16_t p1 = f.emit(mk_sget(phi, 1));
        uint16_t sum = f.emit(mk_bin(OP_XOR, p0, p1));
        f.emit(mk_sink(sum));
        funcs[out_count++] = f;
    }

    // Func 4: Mixed escaping + non-escaping structs (one escapes via OP_ESCAPE_RET, one SROA'd)
    {
        FunctionIR f{};
        f.tag = 0xE5C5;
        uint16_t v1 = f.emit(mk_const(101));
        uint16_t v2 = f.emit(mk_const(202));
        uint16_t v3 = f.emit(mk_const(303));
        uint16_t v4 = f.emit(mk_const(404));
        uint16_t local_pair = f.emit(mk_snew2(v1, v2));
        uint16_t esc_pair = f.emit(mk_snew4(v1, v2, v3, v4));
        uint16_t lx = f.emit(mk_sget(local_pair, 0));
        uint16_t ly = f.emit(mk_sget(local_pair, 1));
        uint16_t sum = f.emit(mk_bin(OP_ADD, lx, ly));
        f.emit(mk_sink(sum));
        uint16_t ez = f.emit(mk_sget(esc_pair, 2));
        f.emit(mk_sink(ez));
        f.emit(mk_escape(esc_pair));
        funcs[out_count++] = f;
    }
}

SroaStats run_sroa_pass(FunctionIR &fn, AccessPathRec *recs, uint32_t &rec_count, uint32_t max_recs) {
    SroaStats stats{};
    bool escaped[MAX_INSNS];
    uint8_t field_read_mask[MAX_INSNS];
    uint8_t struct_nfields[MAX_INSNS];
    // Maps (struct_ssa_id, field_idx) -> scalar local SSA id
    uint16_t field_local[MAX_INSNS][MAX_FIELDS];

    memset(escaped, 0, sizeof(escaped));
    memset(field_read_mask, 0, sizeof(field_read_mask));
    memset(struct_nfields, 0, sizeof(struct_nfields));
    for (uint32_t i = 0; i < MAX_INSNS; i++) {
        for (uint32_t f = 0; f < MAX_FIELDS; f++) field_local[i][f] = INVALID_SSA;
    }

    // Iterated SROA (up to 3 rounds for nested struct-of-struct)
    for (uint32_t round = 0; round < 3; round++) {
        memset(escaped, 0, sizeof(escaped));
        memset(field_read_mask, 0, sizeof(field_read_mask));

        for (uint32_t i = 0; i < fn.count; i++) {
            const Insn &in = fn.insns[i];
            if (in.dead) continue;
            if (in.op == OP_STRUCT_NEW) {
                struct_nfields[i] = in.nfields;
            } else if (in.op == OP_PHI_SELECT) {
                struct_nfields[i] = struct_nfields[in.lhs];
            }
        }

        // Escape propagation fixpoint
        for (uint32_t i = 0; i < fn.count; i++) {
            const Insn &in = fn.insns[i];
            if (in.dead) continue;
            if (in.op == OP_ESCAPE_RET) {
                escaped[in.lhs] = true;
            } else if (in.op == OP_STRUCT_NEW) {
                // Any struct stored inside an un-eliminated outer struct escapes unless outer is eliminated
                for (uint32_t f = 0; f < in.nfields; f++) {
                    uint16_t fv = in.fields[f];
                    if (fn.insns[fv].op == OP_STRUCT_NEW || fn.insns[fv].op == OP_PHI_SELECT) {
                        escaped[fv] = true;
                    }
                }
            }
        }
        bool changed = true;
        while (changed) {
            changed = false;
            for (uint32_t i = 0; i < fn.count; i++) {
                const Insn &in = fn.insns[i];
                if (in.dead) continue;
                if (in.op == OP_PHI_SELECT && (escaped[i] || escaped[in.lhs] || escaped[in.rhs])) {
                    if (!escaped[i] || !escaped[in.lhs] || !escaped[in.rhs]) {
                        escaped[i] = escaped[in.lhs] = escaped[in.rhs] = true;
                        changed = true;
                    }
                }
            }
        }

        // Record field read usage bitmask
        for (uint32_t i = 0; i < fn.count; i++) {
            const Insn &in = fn.insns[i];
            if (in.dead) continue;
            if (in.op == OP_STRUCT_GET && in.field_idx < MAX_FIELDS) {
                field_read_mask[in.lhs] |= (uint8_t)(1u << in.field_idx);
            }
        }

        // Emit access-path records on first round for Wasm 3.0 branch-hint + exception verification
        if (round == 0) {
            for (uint32_t i = 0; i < fn.count; i++) {
                const Insn &in = fn.insns[i];
                if (in.dead) continue;
                if (in.op == OP_STRUCT_GET || in.op == OP_STRUCT_SET) {
                    if (rec_count < max_recs) {
                        recs[rec_count++] = AccessPathRec{
                            in.lhs,
                            escaped[in.lhs] ? 1u : 0u,
                            in.field_idx,
                            field_read_mask[in.lhs],
                        };
                    }
                }
            }
        }

        // Scalar replacement rewrite on a temporary copy of instruction stream
        FunctionIR next{};
        next.tag = fn.tag;
        uint16_t ssa_remap[MAX_INSNS];
        for (uint32_t i = 0; i < MAX_INSNS; i++) ssa_remap[i] = INVALID_SSA;

        bool any_replaced = false;
        for (uint32_t i = 0; i < fn.count; i++) {
            const Insn &in = fn.insns[i];
            if (in.dead) continue;

            if (in.op == OP_STRUCT_NEW && !escaped[i]) {
                if (round == 0) stats.structs_total++;
                stats.structs_eliminated++;
                any_replaced = true;
                for (uint8_t f = 0; f < in.nfields; f++) {
                    if ((field_read_mask[i] & (1u << f)) == 0) {
                        stats.dead_fields_pruned++;
                        continue;
                    }
                    uint16_t src_v = ssa_remap[in.fields[f]] != INVALID_SSA ? ssa_remap[in.fields[f]] : in.fields[f];
                    Insn lset{};
                    lset.op = OP_LOCAL_SET;
                    lset.lhs = src_v;
                    uint16_t loc_id = next.emit(lset);
                    field_local[i][f] = loc_id;
                    stats.wasm_locals_allocated++;
                }
                continue;
            }

            if (in.op == OP_PHI_SELECT && !escaped[i]) {
                any_replaced = true;
                stats.phis_split++;
                uint8_t nf = struct_nfields[i];
                uint16_t cnd = ssa_remap[in.aux] != INVALID_SSA ? ssa_remap[in.aux] : in.aux;
                for (uint8_t f = 0; f < nf; f++) {
                    if ((field_read_mask[i] & (1u << f)) == 0) continue;
                    uint16_t fa = field_local[in.lhs][f];
                    uint16_t fb = field_local[in.rhs][f];
                    if (fa != INVALID_SSA && fb != INVALID_SSA) {
                        Insn sel = mk_phi(cnd, fa, fb);
                        field_local[i][f] = next.emit(sel);
                        stats.wasm_locals_allocated++;
                    }
                }
                continue;
            }

            if (in.op == OP_STRUCT_SET && !escaped[in.lhs]) {
                stats.sets_scalarized++;
                if ((field_read_mask[in.lhs] & (1u << in.field_idx)) == 0) {
                    stats.dead_fields_pruned++;
                    continue;
                }
                uint16_t val = ssa_remap[in.rhs] != INVALID_SSA ? ssa_remap[in.rhs] : in.rhs;
                Insn lset{};
                lset.op = OP_LOCAL_SET;
                lset.lhs = val;
                field_local[in.lhs][in.field_idx] = next.emit(lset);
                continue;
            }

            if (in.op == OP_STRUCT_GET && !escaped[in.lhs]) {
                uint16_t loc = field_local[in.lhs][in.field_idx];
                if (loc != INVALID_SSA) {
                    stats.gets_scalarized++;
                    Insn lget{};
                    lget.op = OP_LOCAL_GET;
                    lget.lhs = loc;
                    ssa_remap[i] = next.emit(lget);
                    continue;
                }
            }

            // Default: copy instruction with remapped SSA operands
            Insn copy = in;
            if (copy.lhs != INVALID_SSA && ssa_remap[copy.lhs] != INVALID_SSA) copy.lhs = ssa_remap[copy.lhs];
            if (copy.rhs != INVALID_SSA && ssa_remap[copy.rhs] != INVALID_SSA) copy.rhs = ssa_remap[copy.rhs];
            if (copy.aux != INVALID_SSA && ssa_remap[copy.aux] != INVALID_SSA) copy.aux = ssa_remap[copy.aux];
            for (uint8_t f = 0; f < copy.nfields; f++) {
                if (copy.fields[f] != INVALID_SSA && ssa_remap[copy.fields[f]] != INVALID_SSA) {
                    copy.fields[f] = ssa_remap[copy.fields[f]];
                }
            }
            ssa_remap[i] = next.emit(copy);
        }

        if (round == 0) {
            for (uint32_t i = 0; i < fn.count; i++) {
                if (fn.insns[i].op == OP_STRUCT_NEW && escaped[i]) {
                    stats.structs_total++;
                    stats.structs_escaped++;
                }
            }
        }
        fn = next;
        if (!any_replaced) break;
    }

    return stats;
}

uint64_t execute_ir(const FunctionIR &fn, uint32_t &out_allocs) {
    struct HeapObj {
        int32_t fields[MAX_FIELDS];
    };
    HeapObj heap[MAX_INSNS];
    int32_t vals[MAX_INSNS];
    memset(heap, 0, sizeof(heap));
    memset(vals, 0, sizeof(vals));
    out_allocs = 0;
    uint32_t next_obj = 1;
    uint64_t hash = 14695981039346656037ULL;

    for (uint32_t i = 0; i < fn.count; i++) {
        const Insn &in = fn.insns[i];
        switch (in.op) {
            case OP_CONST: vals[i] = in.imm; break;
            case OP_ADD:   vals[i] = vals[in.lhs] + vals[in.rhs]; break;
            case OP_MUL:   vals[i] = vals[in.lhs] * vals[in.rhs]; break;
            case OP_XOR:   vals[i] = vals[in.lhs] ^ vals[in.rhs]; break;
            case OP_LOCAL_SET:
            case OP_LOCAL_GET:
                vals[i] = vals[in.lhs];
                break;
            case OP_STRUCT_NEW: {
                uint32_t oid = next_obj++;
                out_allocs++;
                for (uint8_t f = 0; f < in.nfields; f++) {
                    heap[oid].fields[f] = vals[in.fields[f]];
                }
                vals[i] = (int32_t)oid;
                break;
            }
            case OP_STRUCT_GET:
                vals[i] = heap[(uint32_t)vals[in.lhs]].fields[in.field_idx];
                break;
            case OP_STRUCT_SET:
                heap[(uint32_t)vals[in.lhs]].fields[in.field_idx] = vals[in.rhs];
                break;
            case OP_PHI_SELECT:
                vals[i] = (vals[in.aux] != 0) ? vals[in.lhs] : vals[in.rhs];
                break;
            case OP_ESCAPE_RET:
                hash ^= (uint64_t)(uint32_t)heap[(uint32_t)vals[in.lhs]].fields[0];
                hash *= 1099511628211ULL;
                break;
            case OP_SINK_SCALAR:
                hash ^= (uint64_t)(uint32_t)vals[in.lhs];
                hash *= 1099511628211ULL;
                break;
        }
    }
    return hash;
}

} // namespace sroa
