#include "cat_model.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    CatProgram *prog = (CatProgram *)glorp_malloc(sizeof(CatProgram));
    if (!prog || build_cat_program(prog) != 0) {
        return 0ULL;
    }

    CatSimSummary summary;
    uint64_t curve_hash = 0;
    run_cat_simulation(prog, &summary, &curve_hash);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, curve_hash);
    h = glorp_fnv1a64_u64(h, summary.total_events_drawn);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.gross_oep_aal * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.gross_aep_aal * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.net_oep_aal * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.net_aep_aal * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.total_ceded_loss * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.total_reinst_prem * 1000.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.oep_250yr * 100.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.aep_250yr * 100.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(summary.tvar_250yr_aep * 100.0));
    return h;
}
