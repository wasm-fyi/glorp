#include "outliner.hpp"
#include "xxhash.h"
#include <string.h>

struct TokenLoc {
    int16_t fn_id;
    int16_t inst_idx;
};

struct WindowInfo {
    bool    valid;
    uint8_t n_inputs;
    int16_t inputs[4];
    int16_t live_out_val;
    uint64_t canon_key;
};

/* Checks whether instruction window [start .. start + len) in `f` has <= 4 live-in
   values, exactly 1 live-out value (the final instruction's dst), and no OP_ARG/OP_RET/self-call. */
static WindowInfo analyze_window(const Function *f, int start, int len) {
    WindowInfo info;
    memset(&info, 0, sizeof(info));
    info.valid = false;
    if (start < 0 || start + len > f->n_insts || len < 4) return info;

    int16_t def_at[MAX_FN_VALS];
    for (int i = 0; i < MAX_FN_VALS; i++) def_at[i] = -1;

    for (int k = 0; k < len; k++) {
        const Inst &ins = f->insts[start + k];
        if (ins.op == OP_NOP || ins.op == OP_ARG || ins.op == OP_RET || ins.op == OP_CALL) {
            return info;
        }
        if (ins.dst >= 0) def_at[ins.dst] = (int16_t)k;
    }

    int16_t out_val = f->insts[start + len - 1].dst;
    if (out_val < 0) return info;

    /* Verify no intermediate instruction's dst (except out_val) is used outside the window */
    bool used_outside[MAX_FN_VALS];
    memset(used_outside, 0, sizeof(used_outside));
    for (int i = start + len; i < f->n_insts; i++) {
        const Inst &ins = f->insts[i];
        if (ins.op == OP_NOP) continue;
        if (ins.op0 >= 0) used_outside[ins.op0] = true;
        if (ins.op1 >= 0) used_outside[ins.op1] = true;
        if (ins.op2 >= 0) used_outside[ins.op2] = true;
        if (ins.op3 >= 0) used_outside[ins.op3] = true;
    }
    for (int k = 0; k < len - 1; k++) {
        int16_t d = f->insts[start + k].dst;
        if (d >= 0 && d != out_val && used_outside[d]) {
            return info; /* Multiple live-outs -> cannot single-return outline cleanly */
        }
    }

    /* Map external live-ins deterministically in order of first appearance */
    int16_t in_slot[MAX_FN_VALS];
    for (int i = 0; i < MAX_FN_VALS; i++) in_slot[i] = -1;

    uint64_t kh = 0x9e3779b97f4a7c15ULL;
    for (int k = 0; k < len; k++) {
        const Inst &ins = f->insts[start + k];
        auto map_op = [&](int16_t v) -> int32_t {
            if (v < 0) return -1;
            if (def_at[v] >= 0 && def_at[v] < k) {
                return 100 + def_at[v]; /* internal ref to k'th instruction */
            }
            if (in_slot[v] < 0) {
                if (info.n_inputs >= 4) return -999;
                in_slot[v] = info.n_inputs;
                info.inputs[info.n_inputs++] = v;
            }
            return in_slot[v];
        };
        int32_t c0 = map_op(ins.op0);
        int32_t c1 = map_op(ins.op1);
        if (c0 == -999 || c1 == -999) return info;

        uint32_t rec[4] = {
            (uint32_t)ins.op | ((uint32_t)(uint8_t)ins.imm8 << 8),
            (uint32_t)c0,
            (uint32_t)c1,
            (uint32_t)ins.imm0
        };
        kh = XXH64(rec, sizeof(rec), kh);
    }

    info.valid = true;
    info.live_out_val = out_val;
    info.canon_key = kh;
    return info;
}

static uint32_t token_for_inst(const Function *f, int idx) {
    const Inst &ins = f->insts[idx];
    if (ins.op == OP_NOP || ins.op == OP_ARG || ins.op == OP_RET || ins.op == OP_CALL) {
        return 0x80000000u | 0x00F00000u | (uint32_t)ins.op;
    }
    /* Canonicalize shape using op, imm0, imm8, and local-def offset vs external flag */
    auto shape_op = [&](int16_t v) -> uint32_t {
        if (v < 0) return 0;
        for (int j = idx - 1; j >= 0 && j >= idx - 16; j--) {
            if (f->insts[j].dst == v && f->insts[j].op != OP_ARG) {
                return (uint32_t)(idx - j);
            }
        }
        return 0xFFu;
    };
    uint32_t raw[3] = {
        (uint32_t)ins.op | ((uint32_t)(uint8_t)ins.imm8 << 8),
        (shape_op(ins.op0) << 16) | shape_op(ins.op1),
        (uint32_t)ins.imm0
    };
    uint32_t h = (uint32_t)XXH64(raw, sizeof(raw), 0x517cc1b7ULL);
    return h & 0x7FFFFFFFu; /* non-sentinel positive token */
}

OutlinerStats run_ir_outliner(Module *m) {
    OutlinerStats stats;
    memset(&stats, 0, sizeof(stats));
    stats.initial_insts = mod_total_insts(m);

    static SuffixTree st;
    static uint32_t tokens[ST_MAX_TEXT];
    static TokenLoc locs[ST_MAX_TEXT];
    static STCandidate cands[128];

    for (int pass = 0; pass < 6; pass++) {
        int n_tok = 0;
        for (int f = 0; f < m->n_funcs; f++) {
            const Function *fn = &m->funcs[f];
            if (!fn->alive || fn->is_outlined) continue;
            for (int i = 0; i < fn->n_insts && n_tok < ST_MAX_TEXT - 2; i++) {
                if (fn->insts[i].op == OP_NOP) continue;
                tokens[n_tok] = token_for_inst(fn, i);
                locs[n_tok] = TokenLoc{ (int16_t)f, (int16_t)i };
                n_tok++;
            }
            /* Unique per-function sentinel prevents cross-function matches */
            tokens[n_tok] = 0x80000000u | (uint32_t)(f + 1);
            locs[n_tok] = TokenLoc{ -1, -1 };
            n_tok++;
        }
        if (n_tok < 8) break;

        st.build(tokens, n_tok);
        int n_cands = st.collect_candidates(cands, 128, 4, 2);
        stats.st_candidates_seen += n_cands;
        if (n_cands == 0) break;

        bool outlined_any = false;
        for (int ci = 0; ci < n_cands; ci++) {
            STCandidate cand = cands[ci];
            TokenLoc seed_loc = locs[cand.first_pos];
            if (seed_loc.fn_id < 0) continue;

            WindowInfo seed_win = analyze_window(&m->funcs[seed_loc.fn_id], seed_loc.inst_idx, cand.length);
            if (!seed_win.valid) continue;

            /* Find all non-overlapping occurrences across functions matching exact canonical key */
            struct Match { int16_t fn_id; int16_t start; WindowInfo wi; };
            Match matches[32];
            int n_matches = 0;

            for (int pos = 0; pos <= n_tok - cand.length; pos++) {
                if (locs[pos].fn_id < 0) continue;
                bool tok_eq = true;
                for (int k = 0; k < cand.length; k++) {
                    if (tokens[pos + k] != tokens[cand.first_pos + k]) {
                        tok_eq = false;
                        break;
                    }
                }
                if (!tok_eq) continue;

                int16_t fn_id = locs[pos].fn_id;
                int16_t st_idx = locs[pos].inst_idx;
                /* Verify contiguous inside function without NOP gaps */
                if (locs[pos + cand.length - 1].fn_id != fn_id) continue;
                if (locs[pos + cand.length - 1].inst_idx - st_idx + 1 != cand.length) continue;

                /* Non-overlapping check against previous matches in same function */
                bool overlaps = false;
                for (int m_i = 0; m_i < n_matches; m_i++) {
                    if (matches[m_i].fn_id == fn_id && st_idx < matches[m_i].start + cand.length) {
                        overlaps = true;
                        break;
                    }
                }
                if (overlaps) continue;

                WindowInfo wi = analyze_window(&m->funcs[fn_id], st_idx, cand.length);
                if (!wi.valid || wi.canon_key != seed_win.canon_key) continue;
                if (n_matches < 32) {
                    matches[n_matches++] = Match{ fn_id, st_idx, wi };
                }
            }

            /* Check profitability: (occ - 1) * len > occ + 2 */
            if (n_matches < 2 || (n_matches - 1) * cand.length <= n_matches + 2) {
                continue;
            }

            /* Synthesize shared helper function */
            int helper_id = mod_new_func(m, seed_win.n_inputs, true);
            if (helper_id < 0) break;
            Function *hf = &m->funcs[helper_id];
            const Function *src_fn = &m->funcs[matches[0].fn_id];
            int16_t src_start = matches[0].start;

            int16_t arg_vals[4] = { -1, -1, -1, -1 };
            for (int a = 0; a < seed_win.n_inputs; a++) {
                arg_vals[a] = (int16_t)fn_new_val(hf);
                fn_emit(hf, OP_ARG, arg_vals[a], -1, -1, -1, -1, a);
            }

            int16_t local_map[MAX_FN_VALS];
            for (int i = 0; i < MAX_FN_VALS; i++) local_map[i] = -1;
            for (int a = 0; a < seed_win.n_inputs; a++) {
                local_map[matches[0].wi.inputs[a]] = arg_vals[a];
            }

            int16_t last_dst = -1;
            for (int k = 0; k < cand.length; k++) {
                const Inst &sins = src_fn->insts[src_start + k];
                int16_t nd = (sins.dst >= 0) ? (int16_t)fn_new_val(hf) : -1;
                if (sins.dst >= 0) local_map[sins.dst] = nd;
                int16_t no0 = (sins.op0 >= 0) ? local_map[sins.op0] : -1;
                int16_t no1 = (sins.op1 >= 0) ? local_map[sins.op1] : -1;
                fn_emit(hf, sins.op, nd, no0, no1, -1, -1, sins.imm0, sins.imm1, sins.imm8);
                last_dst = nd;
            }
            fn_emit(hf, OP_RET, -1, last_dst, -1, -1, -1, 0);

            /* Replace each matched window with a single OP_CALL helper(...) and compact NOPs */
            for (int mi = 0; mi < n_matches; mi++) {
                Function *cf = &m->funcs[matches[mi].fn_id];
                int16_t st_i = matches[mi].start;
                int16_t out_v = matches[mi].wi.live_out_val;
                int16_t cargs[4] = { -1, -1, -1, -1 };
                for (int a = 0; a < matches[mi].wi.n_inputs; a++) {
                    cargs[a] = matches[mi].wi.inputs[a];
                }
                cf->insts[st_i] = Inst{
                    OP_CALL, 0, out_v, cargs[0], cargs[1], cargs[2], cargs[3],
                    helper_id, (int32_t)matches[mi].wi.n_inputs
                };
                for (int k = 1; k < cand.length; k++) {
                    cf->insts[st_i + k].op = OP_NOP;
                }
                stats.call_sites_replaced++;
            }

            /* Compact NOPs inside modified functions */
            for (int f = 0; f < m->n_funcs; f++) {
                Function *cf = &m->funcs[f];
                if (!cf->alive || cf->is_outlined) continue;
                int w = 0;
                for (int i = 0; i < cf->n_insts; i++) {
                    if (cf->insts[i].op != OP_NOP) {
                        cf->insts[w++] = cf->insts[i];
                    }
                }
                cf->n_insts = (uint16_t)w;
            }

            stats.outlined_helpers++;
            outlined_any = true;
            break; /* Rebuild suffix tree after mutating module */
        }
        if (!outlined_any) break;
    }

    stats.final_insts = mod_total_insts(m);
    return stats;
}
