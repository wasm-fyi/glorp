#include "stomp.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    stomp::EdtGrid edt;
    stomp::build_workspace_edt(edt);

    const float starts[2][stomp::DOF] = {
        {-0.85f, 0.75f, 0.30f, 0.55f, 0.15f, -0.25f},
        { 1.15f, 0.65f, 0.40f, 0.45f, -0.20f, 0.30f}
    };
    const float goals[2][stomp::DOF] = {
        { 0.90f, 0.85f, 0.45f, 0.50f, -0.30f, 0.25f},
        {-1.05f, 0.70f, 0.25f, 0.65f,  0.25f, -0.35f}
    };

    uint64_t h = 0x4605ULL;
    for (int run = 0; run < 2; run++) {
        stomp::StompResult r = stomp::run_stomp_optimization(
            edt, starts[run], goals[run], 0x46050000ULL + (uint64_t)run * 9973ULL);
        uint64_t rec[4] = {
            (uint64_t)(r.init_cost * 100.0f),
            (uint64_t)(r.final_cost * 100.0f),
            (uint64_t)((r.min_clearance + 1.0f) * 10000.0f),
            r.audit_digest
        };
        h = XXH64(rec, sizeof(rec), h);
        h = XXH64(r.traj, sizeof(r.traj), h);
    }
    return h;
}
