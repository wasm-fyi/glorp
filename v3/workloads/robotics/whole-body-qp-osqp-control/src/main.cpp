#include "wbc.hpp"
#include "xxhash.h"

static inline int64_t qround(double v) {
    return (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    RobotState *st = (RobotState *)glorp_malloc(sizeof(RobotState));
    WbcTask *task = (WbcTask *)glorp_malloc(sizeof(WbcTask));
    WbcQpProblem *qp = (WbcQpProblem *)glorp_malloc(sizeof(WbcQpProblem));
    OsqpWorkspace *ws = (OsqpWorkspace *)glorp_malloc(sizeof(OsqpWorkspace));
    WbcStepSummary *sum = (WbcStepSummary *)glorp_malloc(sizeof(WbcStepSummary));

    uint64_t acc_hash = glorp_fnv1a64_init();
    const double dt = 0.005;

    // Run 3 whole-body locomotion & manipulation phases, 15 control ticks each (45 QPs)
    for (int32_t phase = 0; phase < 3; phase++) {
        wbc_init_state(st, phase);
        osqp_init_workspace(ws);

        for (int32_t tick = 0; tick < 15; tick++) {
            wbc_update_task(st, task, tick);
            wbc_build_qp(st, task, qp);
            int32_t conv = osqp_solve(qp, ws, 200, tick > 0);
            wbc_extract_summary(qp, ws, sum);
            wbc_integrate_state(st, ws->x, dt);

            // Quantize physical quantities deterministically (1e-6 precision) and hash with XXH64
            int64_t quantized[32];
            int qn = 0;
            for (int c = 0; c < 3; c++) quantized[qn++] = qround(sum->com_acc[c] * 1e6);
            quantized[qn++] = qround(sum->total_fz * 1e6);
            for (int j = 0; j < 12; j++) quantized[qn++] = qround(sum->tau[j] * 1e5);
            for (int f = 0; f < WBC_NF; f++) quantized[qn++] = qround(sum->f_contact[f] * 1e5);
            quantized[qn++] = (int64_t)conv;
            quantized[qn++] = (int64_t)sum->iters;
            quantized[qn++] = (int64_t)sum->active_fp;
            quantized[qn++] = (int64_t)ws->refactor_count;

            uint64_t step_h = XXH64(quantized, (size_t)qn * sizeof(int64_t), (uint64_t)(phase * 100 + tick));
            acc_hash = glorp_fnv1a64_u64(acc_hash, step_h);
        }
    }

    return acc_hash;
}
