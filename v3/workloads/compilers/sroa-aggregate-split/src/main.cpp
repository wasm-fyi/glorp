#include "sroa_ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    sroa::FunctionIR *funcs = (sroa::FunctionIR *)glorp_malloc(8 * sizeof(sroa::FunctionIR));
    sroa::AccessPathRec *recs = (sroa::AccessPathRec *)glorp_malloc(256 * sizeof(sroa::AccessPathRec));
    uint32_t fcount = 0;
    uint32_t rec_count = 0;
    sroa::build_sroa_suite(funcs, fcount);

    /* Add an explicit out-of-range field record to exercise Wasm3 $tag_bad_field exception path */
    recs[rec_count++] = sroa::AccessPathRec{ 99, 0, 5, 0xf };

    uint64_t acc = 0xcbf29ce484222325ULL;
    uint32_t eq_ok = 0;
    uint32_t total_elims = 0;

    for (uint32_t i = 0; i < fcount; i++) {
        uint32_t pre_allocs = 0, post_allocs = 0;
        uint64_t pre_val = sroa::execute_ir(funcs[i], pre_allocs);
        sroa::SroaStats st = sroa::run_sroa_pass(funcs[i], recs, rec_count, 256);
        uint64_t post_val = sroa::execute_ir(funcs[i], post_allocs);

        if (pre_val == post_val && post_allocs <= pre_allocs) {
            eq_ok++;
        }
        total_elims += st.structs_eliminated;

        acc = glorp_fnv1a64_u64(acc, funcs[i].tag);
        acc = glorp_fnv1a64_u64(acc, pre_val);
        acc = glorp_fnv1a64_u64(acc, post_val);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)pre_allocs << 32) | post_allocs);
        acc = XXH64(&st, sizeof(st), acc);
    }

    int32_t rt_hash = sroa_verify_escape_paths(recs, (int32_t)rec_count);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)rt_hash);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)eq_ok << 32) | total_elims);
    return XXH64(&acc, sizeof(acc), 0x53524F41ULL);
}
