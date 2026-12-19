#include "cfg.h"

/* Case 0: Simple bounded loop 0..N-1 (all checks proved safe via narrowing) */
static void build_simple_loop(IRCFG *c, int seed) {
    cfg_init(c);
    int N = 16 + (seed & 31);
    cfg_add_threshold(c, N);
    cfg_add_threshold(c, N - 1);

    int b0 = cfg_new_block(c);
    int bHdr = cfg_new_block(c);
    int bBody = cfg_new_block(c);
    int bExit = cfg_new_block(c);

    int vN = cfg_new_var(c), v0 = cfg_new_var(c), v1 = cfg_new_var(c);
    int vi = cfg_new_var(c), vSum = cfg_new_var(c), vCond = cfg_new_var(c);
    int vNext = cfg_new_var(c), vSumNext = cfg_new_var(c);

    cfg_emit(c, b0, IR_PARAM, vN, -1, -1, 0, N, N);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v1, -1, -1, 1, 0, 0);
    cfg_emit(c, b0, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bHdr, IR_PHI, vi, v0, vNext, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_PHI, vSum, v0, vSumNext, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_CMP, vCond, vi, vN, CMP_LT, 0, 0);
    cfg_emit(c, bHdr, IR_BRCOND, -1, vCond, -1, bBody, bExit, 0);

    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vi, vN, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vSumNext, vSum, vi, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vNext, vi, v1, 0, 0, 0);
    cfg_emit(c, bBody, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bExit, IR_RET, -1, vSum, -1, 0, 0, 0);
    cfg_finalize(c);
}

/* Case 1: Strided i += 4 SIMD-aligned loop proving i+0..i+3 safe & 4-byte aligned */
static void build_strided_aligned_loop(IRCFG *c, int seed) {
    cfg_init(c);
    int N = 32 + ((seed & 7) * 4);
    cfg_add_threshold(c, N);
    cfg_add_threshold(c, N - 3);

    int b0 = cfg_new_block(c);
    int bHdr = cfg_new_block(c);
    int bBody = cfg_new_block(c);
    int bExit = cfg_new_block(c);

    int vN = cfg_new_var(c), vLim = cfg_new_var(c);
    int v0 = cfg_new_var(c), v3 = cfg_new_var(c), v4 = cfg_new_var(c);
    int vi = cfg_new_var(c), vAcc = cfg_new_var(c), vCond = cfg_new_var(c);
    int vi3 = cfg_new_var(c), vNext = cfg_new_var(c), vAcc2 = cfg_new_var(c);

    cfg_emit(c, b0, IR_CONST, vN, -1, -1, N, 0, 0);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v3, -1, -1, 3, 0, 0);
    cfg_emit(c, b0, IR_CONST, v4, -1, -1, 4, 0, 0);
    cfg_emit(c, b0, IR_SUB, vLim, vN, v3, 0, 0, 0);
    cfg_emit(c, b0, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bHdr, IR_PHI, vi, v0, vNext, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_PHI, vAcc, v0, vAcc2, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_CMP, vCond, vi, vLim, CMP_LT, 0, 0);
    cfg_emit(c, bHdr, IR_BRCOND, -1, vCond, -1, bBody, bExit, 0);

    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vi, vN, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vi3, vi, v3, 0, 0, 0);
    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vi3, vN, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vAcc2, vAcc, vi3, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vNext, vi, v4, 0, 0, 0);
    cfg_emit(c, bBody, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bExit, IR_RET, -1, vAcc, -1, 0, 0, 0);
    cfg_finalize(c);
}

/* Case 2: Ring-buffer modular wraparound (idx = (pos + k) & 63) inside len=64 */
static void build_ring_buffer_loop(IRCFG *c, int seed) {
    cfg_init(c);
    int steps = 20 + (seed & 15);
    cfg_add_threshold(c, steps);
    cfg_add_threshold(c, 63);
    cfg_add_threshold(c, 64);

    int b0 = cfg_new_block(c);
    int bHdr = cfg_new_block(c);
    int bBody = cfg_new_block(c);
    int bExit = cfg_new_block(c);

    int vSteps = cfg_new_var(c), vCap = cfg_new_var(c), vMask = cfg_new_var(c);
    int v0 = cfg_new_var(c), v1 = cfg_new_var(c), vPos = cfg_new_var(c);
    int vk = cfg_new_var(c), vAcc = cfg_new_var(c), vCond = cfg_new_var(c);
    int vSum = cfg_new_var(c), vIdx = cfg_new_var(c), vKNext = cfg_new_var(c), vAcc2 = cfg_new_var(c);

    cfg_emit(c, b0, IR_CONST, vSteps, -1, -1, steps, 0, 0);
    cfg_emit(c, b0, IR_CONST, vCap, -1, -1, 64, 0, 0);
    cfg_emit(c, b0, IR_CONST, vMask, -1, -1, 63, 0, 0);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v1, -1, -1, 1, 0, 0);
    cfg_emit(c, b0, IR_PARAM, vPos, -1, -1, 0, 0, 200);
    cfg_emit(c, b0, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bHdr, IR_PHI, vk, v0, vKNext, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_PHI, vAcc, v0, vAcc2, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_CMP, vCond, vk, vSteps, CMP_LT, 0, 0);
    cfg_emit(c, bHdr, IR_BRCOND, -1, vCond, -1, bBody, bExit, 0);

    cfg_emit(c, bBody, IR_ADD, vSum, vPos, vk, 0, 0, 0);
    cfg_emit(c, bBody, IR_AND, vIdx, vSum, vMask, 0, 0, 0);
    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vIdx, vCap, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vAcc2, vAcc, vIdx, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vKNext, vk, v1, 0, 0, 0);
    cfg_emit(c, bBody, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bExit, IR_RET, -1, vAcc, -1, 0, 0, 0);
    cfg_finalize(c);
}

/* Case 3: Intentional off-by-one unsafe loop (i starts at N -> MUST RETAIN bounds check!) */
static void build_unsafe_off_by_one(IRCFG *c, int seed) {
    cfg_init(c);
    int N = 16 + (seed & 15);
    cfg_add_threshold(c, N);

    int b0 = cfg_new_block(c);
    int bHdr = cfg_new_block(c);
    int bBody = cfg_new_block(c);
    int bExit = cfg_new_block(c);

    int vN = cfg_new_var(c), v0 = cfg_new_var(c), v1 = cfg_new_var(c);
    int vi = cfg_new_var(c), vAcc = cfg_new_var(c), vCond = cfg_new_var(c);
    int vNext = cfg_new_var(c), vAcc2 = cfg_new_var(c);

    cfg_emit(c, b0, IR_CONST, vN, -1, -1, N, 0, 0);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v1, -1, -1, 1, 0, 0);
    cfg_emit(c, b0, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bHdr, IR_PHI, vi, vN, vNext, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_PHI, vAcc, v0, vAcc2, b0, bBody, 0);
    cfg_emit(c, bHdr, IR_CMP, vCond, vi, v0, CMP_GE, 0, 0);
    cfg_emit(c, bHdr, IR_BRCOND, -1, vCond, -1, bBody, bExit, 0);

    /* Unsafe when vi == N! Must NOT be eliminated! */
    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vi, vN, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vAcc2, vAcc, vi, 0, 0, 0);
    cfg_emit(c, bBody, IR_SUB, vNext, vi, v1, 0, 0, 0);
    cfg_emit(c, bBody, IR_BR, -1, -1, -1, bHdr, 0, 0);

    cfg_emit(c, bExit, IR_RET, -1, vAcc, -1, 0, 0, 0);
    cfg_finalize(c);
}

/* Case 4: Guarded bitmask parity + upper bound check ((x & 3) == 0 && x < N-3) */
static void build_bitmask_guarded_access(IRCFG *c, int seed) {
    cfg_init(c);
    int N = 64;
    cfg_add_threshold(c, N);
    cfg_add_threshold(c, N - 4);

    int b0 = cfg_new_block(c);
    int b1 = cfg_new_block(c);
    int bSafe = cfg_new_block(c);
    int bDone = cfg_new_block(c);

    int vx = cfg_new_var(c), v0 = cfg_new_var(c), v2 = cfg_new_var(c), v3 = cfg_new_var(c);
    int vN = cfg_new_var(c), vLim = cfg_new_var(c);
    int cLow = cfg_new_var(c), cHi = cfg_new_var(c), cMod = cfg_new_var(c);
    int vIdx2 = cfg_new_var(c), vRet = cfg_new_var(c);

    cfg_emit(c, b0, IR_PARAM, vx, -1, -1, 0, -50, 200);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v2, -1, -1, 2, 0, 0);
    cfg_emit(c, b0, IR_CONST, v3, -1, -1, 3, 0, 0);
    cfg_emit(c, b0, IR_CONST, vN, -1, -1, N, 0, 0);
    cfg_emit(c, b0, IR_CONST, vLim, -1, -1, N - 3, 0, 0);
    cfg_emit(c, b0, IR_CMP, cLow, vx, v0, CMP_GE, 0, 0);
    cfg_emit(c, b0, IR_BRCOND, -1, cLow, -1, b1, bDone, 0);

    cfg_emit(c, b1, IR_CMP, cHi, vx, vLim, CMP_LT, 0, 0);
    cfg_emit(c, b1, IR_BRCOND, -1, cHi, -1, bSafe, bDone, 0);

    /* Inside bSafe, vx in [0, 60] (since vx < 61), wait check congruence refinement on b2 */
    int bCheck = cfg_new_block(c);
    cfg_emit(c, bSafe, IR_BITMASK_EQ, cMod, vx, -1, 3, 0, 0);
    cfg_emit(c, bSafe, IR_BRCOND, -1, cMod, -1, bCheck, bDone, 0);

    /* In bCheck: vx in [0, 60] AND vx === 0 (mod 4) -> Granger reduction tightens hi to 60! */
    cfg_emit(c, bCheck, IR_ADD, vIdx2, vx, v2, 0, 0, 0);
    cfg_emit(c, bCheck, IR_BOUNDS_CHECK, -1, vIdx2, vN, 0, 0, 0);
    cfg_emit(c, bCheck, IR_BR, -1, -1, -1, bDone, 0, 0);

    cfg_emit(c, bDone, IR_ADD, vRet, vx, v3, 0, 0, 0);
    cfg_emit(c, bDone, IR_RET, -1, vRet, -1, 0, 0, 0);
    (void)seed;
    cfg_finalize(c);
}

/* Case 5: Nested 2D matrix traversal (i in 0..R, j in 0..C -> i*C + j in [0, R*C-1]) */
static void build_nested_2d_loop(IRCFG *c, int seed) {
    cfg_init(c);
    int R = 8 + (seed & 3);
    int C = 8 + ((seed >> 2) & 3);
    int RC = R * C;
    cfg_add_threshold(c, R);
    cfg_add_threshold(c, C);
    cfg_add_threshold(c, RC);

    int b0 = cfg_new_block(c);
    int bOuter = cfg_new_block(c);
    int bInner = cfg_new_block(c);
    int bBody = cfg_new_block(c);
    int bOuterLatch = cfg_new_block(c);
    int bExit = cfg_new_block(c);

    int vR = cfg_new_var(c), vC = cfg_new_var(c), vRC = cfg_new_var(c);
    int v0 = cfg_new_var(c), v1 = cfg_new_var(c);
    int vi = cfg_new_var(c), vj = cfg_new_var(c), vSum = cfg_new_var(c);
    int vSumIn = cfg_new_var(c), vSumBody = cfg_new_var(c);
    int cOut = cfg_new_var(c), cIn = cfg_new_var(c);
    int vRow = cfg_new_var(c), vIdx = cfg_new_var(c);
    int vjNext = cfg_new_var(c), viNext = cfg_new_var(c);

    cfg_emit(c, b0, IR_CONST, vR, -1, -1, R, 0, 0);
    cfg_emit(c, b0, IR_CONST, vC, -1, -1, C, 0, 0);
    cfg_emit(c, b0, IR_CONST, vRC, -1, -1, RC, 0, 0);
    cfg_emit(c, b0, IR_CONST, v0, -1, -1, 0, 0, 0);
    cfg_emit(c, b0, IR_CONST, v1, -1, -1, 1, 0, 0);
    cfg_emit(c, b0, IR_BR, -1, -1, -1, bOuter, 0, 0);

    cfg_emit(c, bOuter, IR_PHI, vi, v0, viNext, b0, bOuterLatch, 0);
    cfg_emit(c, bOuter, IR_PHI, vSum, v0, vSumIn, b0, bOuterLatch, 0);
    cfg_emit(c, bOuter, IR_CMP, cOut, vi, vR, CMP_LT, 0, 0);
    cfg_emit(c, bOuter, IR_BRCOND, -1, cOut, -1, bInner, bExit, 0);

    cfg_emit(c, bInner, IR_PHI, vj, v0, vjNext, bOuter, bBody, 0);
    cfg_emit(c, bInner, IR_PHI, vSumIn, vSum, vSumBody, bOuter, bBody, 0);
    cfg_emit(c, bInner, IR_CMP, cIn, vj, vC, CMP_LT, 0, 0);
    cfg_emit(c, bInner, IR_BRCOND, -1, cIn, -1, bBody, bOuterLatch, 0);

    cfg_emit(c, bBody, IR_MUL, vRow, vi, vC, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vIdx, vRow, vj, 0, 0, 0);
    cfg_emit(c, bBody, IR_BOUNDS_CHECK, -1, vIdx, vRC, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vSumBody, vSumIn, vIdx, 0, 0, 0);
    cfg_emit(c, bBody, IR_ADD, vjNext, vj, v1, 0, 0, 0);
    cfg_emit(c, bBody, IR_BR, -1, -1, -1, bInner, 0, 0);

    cfg_emit(c, bOuterLatch, IR_ADD, viNext, vi, v1, 0, 0, 0);
    cfg_emit(c, bOuterLatch, IR_BR, -1, -1, -1, bOuter, 0, 0);

    cfg_emit(c, bExit, IR_RET, -1, vSum, -1, 0, 0, 0);
    cfg_finalize(c);
}

void build_abs_corpus(IRCFG *c, int kind, int seed) {
    switch (kind % 6) {
        case 0: build_simple_loop(c, seed); break;
        case 1: build_strided_aligned_loop(c, seed); break;
        case 2: build_ring_buffer_loop(c, seed); break;
        case 3: build_unsafe_off_by_one(c, seed); break;
        case 4: build_bitmask_guarded_access(c, seed); break;
        default: build_nested_2d_loop(c, seed); break;
    }
}
