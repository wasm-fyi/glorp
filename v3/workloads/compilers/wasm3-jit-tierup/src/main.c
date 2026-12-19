#include "wasm_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint64_t hash_cfg_summary(const WasmModule *mod, uint64_t seed) {
    uint64_t acc = seed;
    for (uint32_t fi = 0; fi < mod->num_funcs; fi++) {
        const WasmCFG *cfg = &mod->funcs[fi].cfg;
        uint32_t meta[4] = {cfg->num_blocks, cfg->num_rpo, cfg->num_loops, cfg->max_loop_depth};
        acc = XXH64(meta, sizeof(meta), acc ^ ((uint64_t)fi * 0x9E3779B97F4A7C15ULL));
        for (uint32_t b = 0; b < cfg->num_blocks; b++) {
            const WasmBasicBlock *bb = &cfg->blocks[b];
            uint32_t bdata[5] = {
                bb->id,
                (uint32_t)bb->rpo_num,
                (uint32_t)bb->idom,
                ((uint32_t)bb->loop_depth << 8) | bb->num_succs,
                bb->ends_in_trap
            };
            acc = XXH64(bdata, sizeof(bdata), acc);
        }
    }
    return acc;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t total_hash = 0x243F6A8885A308D3ULL;
    RecompileStats agg;
    memset(&agg, 0, sizeof(agg));

    /* Recompile 12 variant seeds x 6 distinct Wasm modules = 72 full tier-up pipelines */
    for (uint32_t round = 0; round < 12; round++) {
        glorp_heap_reset();

        for (uint32_t m = 0; m < NUM_CORPUS_MODULES; m++) {
            uint32_t seed = (round * 131u + m * 37u + 17u);

            /* 1. Synthesize baseline Core Wasm 1.0/2.0 binary */
            ByteBuf src_bin;
            corpus_build_module(m, seed, &src_bin);

            /* 2. Decode binary into Wasm IR via tail-call dispatch */
            WasmModule mod;
            RecompileStats st;
            memset(&st, 0, sizeof(st));
            if (!wasm_decode_module(src_bin.data, src_bin.len, &mod, &st)) {
                return 0xDEAD0001ULL | ((uint64_t)m << 16) | round;
            }

            /* 3. Lift structured control flow into CFG + Dominators + Loops */
            cfg_lift_module(&mod, &st);
            total_hash = hash_cfg_summary(&mod, total_hash);

            /* 4. Run PGO profiler + 4-pass Wasm 3.0 tier-up optimization pipeline */
            pgo_and_optimize_module(&mod, seed ^ 0xA5A5u, &st);

            /* 5. Re-emit Wasm 3.0 binary (return_call, extended-const, metadata.code.branch_hint) */
            ByteBuf out_bin;
            if (!wasm3_emit_module(&mod, &out_bin, &st)) {
                return 0xDEAD0002ULL | ((uint64_t)m << 16) | round;
            }

            /* 6. Structurally verify emitted Wasm 3.0 binary & branch-hint offsets */
            if (!wasm3_verify_emitted(out_bin.data, out_bin.len, &st)) {
                return 0xDEAD0003ULL | ((uint64_t)m << 16) | round;
            }

            /* 7. Hash emitted Wasm 3.0 binary + optimization counters via XXH64 */
            total_hash = XXH64(out_bin.data, out_bin.len, total_hash ^ (uint64_t)seed);
            total_hash = XXH64(&st, sizeof(st), total_hash);

            agg.funcs_decoded         += st.funcs_decoded;
            agg.insns_decoded         += st.insns_decoded;
            agg.cfg_blocks            += st.cfg_blocks;
            agg.cfg_loops             += st.cfg_loops;
            agg.pgo_steps             += st.pgo_steps;
            agg.tail_calls_direct     += st.tail_calls_direct;
            agg.tail_calls_indirect   += st.tail_calls_indirect;
            agg.extended_consts       += st.extended_consts;
            agg.branch_hints_likely   += st.branch_hints_likely;
            agg.branch_hints_unlikely += st.branch_hints_unlikely;
            agg.peephole_folded       += st.peephole_folded;
            agg.dead_insns_removed    += st.dead_insns_removed;
            agg.validated_hints       += st.validated_hints;
            agg.validated_tail_calls  += st.validated_tail_calls;
            agg.emitted_bytes         += st.emitted_bytes;
        }
    }

    /* Sanity invariant: every optimization class must have fired meaningfully */
    if (agg.validated_tail_calls == 0 || agg.validated_hints == 0 || agg.extended_consts == 0) {
        return 0xDEADFFFFULL;
    }

    total_hash = XXH64(&agg, sizeof(agg), total_hash);
    return total_hash;
}
