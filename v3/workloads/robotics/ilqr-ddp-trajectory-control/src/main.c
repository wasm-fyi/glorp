#include "ddp.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

/* Freestanding wasm64 compiler-rt 128-bit multiply used by LLVM overflow checks */
__attribute__((used))
__uint128_t __multi3(__uint128_t a, __uint128_t b) {
    uint64_t a_lo = (uint64_t)a, a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b, b_hi = (uint64_t)(b >> 64);
    uint64_t a0 = (uint32_t)a_lo, a1 = a_lo >> 32;
    uint64_t b0 = (uint32_t)b_lo, b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
                + a_lo * b_hi + a_hi * b_lo;
    return ((__uint128_t)hi << 64) | lo;
}

static uint64_t q64(double x) {
    if (isnan(x)) return 0xDEADBEEFULL;
    return (uint64_t)(int64_t)floor(x * 1e6 + 0.5);
}

static DdpWorkspace alloc_ws(int32_t nx, int32_t nu, int32_t T) {
    DdpWorkspace ws;
    memset(&ws, 0, sizeof(ws));
    ws.X     = (double *)glorp_calloc((size_t)((T + 1) * nx), sizeof(double));
    ws.U     = (double *)glorp_calloc((size_t)(T * nu), sizeof(double));
    ws.X_new = (double *)glorp_calloc((size_t)((T + 1) * nx), sizeof(double));
    ws.U_new = (double *)glorp_calloc((size_t)(T * nu), sizeof(double));
    ws.K     = (double *)glorp_calloc((size_t)(T * nu * nx), sizeof(double));
    ws.k     = (double *)glorp_calloc((size_t)(T * nu), sizeof(double));
    return ws;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t summary[32];
    size_t slen = 0;

    /* Problem A: Nonlinear underactuated Cart-Pole swing-up */
    {
        DdpProblem p;
        memset(&p, 0, sizeof(p));
        p.sys_id = 0;
        p.nx = 4;
        p.nu = 1;
        p.horizon = 100;
        p.dt = 0.025;
        p.u_min[0] = -12.0;
        p.u_max[0] =  12.0;
        p.x0[0] = 0.0; p.x0[1] = 3.141592653589793; p.x0[2] = 0.0; p.x0[3] = 0.0;
        p.x_goal[0] = 0.0; p.x_goal[1] = 0.0; p.x_goal[2] = 0.0; p.x_goal[3] = 0.0;

        DdpWorkspace ws = alloc_ws(p.nx, p.nu, p.horizon);
        for (int32_t t = 0; t < p.horizon; t++) {
            ws.U[t] = 2.0 * sin(0.12 * (double)t);
        }
        ddp_solve(&p, &ws, 35);

        summary[slen++] = q64(ws.init_cost);
        summary[slen++] = q64(ws.final_cost);
        summary[slen++] = q64(ws.goal_err);
        summary[slen++] = (uint64_t)ws.accepted_steps;
        summary[slen++] = (uint64_t)ws.iters_used;
        summary[slen++] = XXH64(ws.X, (size_t)((p.horizon + 1) * p.nx) * sizeof(double), 0xDD01);
        summary[slen++] = XXH64(ws.U, (size_t)(p.horizon * p.nu) * sizeof(double), 0xDD02);
    }

    /* Problem B: 6-DOF Planar Quadrotor agile obstacle-slalom trajectory */
    {
        DdpProblem p;
        memset(&p, 0, sizeof(p));
        p.sys_id = 1;
        p.nx = 6;
        p.nu = 2;
        p.horizon = 80;
        p.dt = 0.03;
        p.u_min[0] = 0.2; p.u_min[1] = 0.2;
        p.u_max[0] = 13.0; p.u_max[1] = 13.0;
        p.x0[0] = 0.0; p.x0[1] = 0.4;
        p.x_goal[0] = 4.2; p.x_goal[1] = 2.4;
        p.num_obs = 2;
        p.obs_x[0] = 1.6; p.obs_z[0] = 1.1; p.obs_r[0] = 0.55;
        p.obs_x[1] = 3.0; p.obs_z[1] = 2.0; p.obs_r[1] = 0.50;

        DdpWorkspace ws = alloc_ws(p.nx, p.nu, p.horizon);
        double u_hover = 0.5 * 1.15 * 9.81;
        for (int32_t t = 0; t < p.horizon; t++) {
            ws.U[t * 2 + 0] = u_hover + 0.3;
            ws.U[t * 2 + 1] = u_hover + 0.25;
        }
        ddp_solve(&p, &ws, 30);

        summary[slen++] = q64(ws.init_cost);
        summary[slen++] = q64(ws.final_cost);
        summary[slen++] = q64(ws.goal_err);
        summary[slen++] = (uint64_t)ws.accepted_steps;
        summary[slen++] = (uint64_t)ws.iters_used;
        summary[slen++] = XXH64(ws.X, (size_t)((p.horizon + 1) * p.nx) * sizeof(double), 0xDD03);
        summary[slen++] = XXH64(ws.U, (size_t)(p.horizon * p.nu) * sizeof(double), 0xDD04);
    }

    return XXH64(summary, slen * sizeof(uint64_t), 0x694C5152444450ULL);
}
