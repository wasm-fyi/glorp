module main;

import ir_types;
import rewriter;
import programs;

@nogc nothrow:

__gshared RegAllocWorkspace g_ws = void;

ulong hashAllocation(ulong h, const RegAllocWorkspace* ws) {
    h = fnv1a64(h, cast(ulong)ws.num_regs);
    h = fnv1a64(h, cast(ulong)ws.num_instrs);
    h = fnv1a64(h, cast(ulong)ws.stats.rewrite_rounds);
    h = fnv1a64(h, cast(ulong)ws.stats.total_spills);
    h = fnv1a64(h, cast(ulong)ws.stats.stack_slots);
    h = fnv1a64(h, cast(ulong)ws.stats.coalesced_moves);
    h = fnv1a64(h, cast(ulong)ws.stats.frozen_moves);
    h = fnv1a64(h, cast(ulong)ws.stats.constrained_moves);
    h = fnv1a64(h, cast(ulong)ws.stats.simplified_nodes);
    h = fnv1a64(h, cast(ulong)ws.stats.interference_edges);
    h = fnv1a64(h, cast(ulong)ws.stats.liveness_iters);

    for (int r = 0; r < ws.num_regs; ++r) {
        h = fnv1a64(h, cast(ulong)(ws.color[r] + 1));
    }

    int live_moves = 0;
    for (int i = 0; i < ws.num_instrs; ++i) {
        const Instr* ins = &ws.instrs[i];
        if (!ins.dead && ins.op == OP_MOV) live_moves++;
        h = fnv1a64(h, cast(ulong)ins.op | (cast(ulong)ins.dead << 8));
    }
    h = fnv1a64(h, cast(ulong)live_moves);
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // 0. Exact ABI + Coalescing Diamond Self-Check (K=6)
    buildDiamondAbiTest(&g_ws);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0001UL;
    if (g_ws.stats.total_spills != 0 || g_ws.stats.coalesced_moves == 0) return 0xDEAD0002UL;
    h = hashAllocation(h, &g_ws);

    // 1. Unrolled 4x4 Matrix Multiply Kernel under K=8 (high spill pressure) and K=14
    buildMatMul4x4Kernel(&g_ws, 8);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0010UL;
    if (g_ws.stats.total_spills == 0) return 0xDEAD0011UL; // Must exercise spill rewriting!
    h = hashAllocation(h, &g_ws);

    buildMatMul4x4Kernel(&g_ws, 14);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0012UL;
    h = hashAllocation(h, &g_ws);

    // 2. Nested 2D Stencil Loop with SSA Phi-Copy Webs under K=8 and K=12
    buildStencilPhiLoop(&g_ws, 8);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0020UL;
    h = hashAllocation(h, &g_ws);

    buildStencilPhiLoop(&g_ws, 12);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0021UL;
    h = hashAllocation(h, &g_ws);

    // 3. Multi-Block State Machine Dispatcher with Call Clobbers (K=8, K=12)
    buildDispatcherCfg(&g_ws, 8);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0030UL;
    h = hashAllocation(h, &g_ws);

    buildDispatcherCfg(&g_ws, 12);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0031UL;
    h = hashAllocation(h, &g_ws);

    // 4. ARX Cryptographic Mixing Network (dense 16-word clique, K=8 and K=12)
    buildArxCryptoNetwork(&g_ws, 8);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0040UL;
    if (g_ws.stats.total_spills == 0) return 0xDEAD0041UL;
    h = hashAllocation(h, &g_ws);

    buildArxCryptoNetwork(&g_ws, 12);
    if (!allocateRegisters(&g_ws)) return 0xDEAD0042UL;
    h = hashAllocation(h, &g_ws);

    return h;
}
