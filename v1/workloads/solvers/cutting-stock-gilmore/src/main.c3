module main;

import types;
import colgen;
import instances;

CutStockWorkspace g_ws;
CutStockInstance g_inst;

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 14695981039346656037;

    // 1. Classic Chvatal/Gilmore-Gomory benchmark (LP = 452.25 -> 4522500)
    instances::build_classic_chvatal(&g_inst);
    CutStockResult r0 = colgen::solve_cutting_stock(&g_ws, &g_inst);
    if (!r0.verified) return 0xDEAD0001;
    // Verify exact textbook LP lower bound 452.25
    if (r0.lp_rolls_scaled < 4522490 || r0.lp_rolls_scaled > 4522510) {
        return 0xDEAD0002;
    }
    digest = fnv_mix(digest, r0.lp_rolls_scaled);
    digest = fnv_mix(digest, (ulong)r0.ip_rolls);
    digest = fnv_mix(digest, (ulong)r0.trim_waste);

    // 2. Suite of 8 industrial paper-mill & steel-coil cutting stock instances
    uint[8] stock_lens = { 1000, 1200, 1500, 1800, 2000, 2400, 2800, 3000 };
    uint[8] item_cnts  = {   12,   16,   20,   24,   28,   32,   36,   40 };
    for (uint k = 0; k < 8; k++) {
        instances::build_industrial_instance(&g_inst, stock_lens[k], item_cnts[k], 0x9E37_0001 + (ulong)k * 10007);
        CutStockResult r = colgen::solve_cutting_stock(&g_ws, &g_inst);
        if (!r.verified) {
            return 0xDEAD1000 + (ulong)k;
        }
        digest = fnv_mix(digest, r.lp_rolls_scaled);
        digest = fnv_mix(digest, (ulong)r.ip_rolls);
        digest = fnv_mix(digest, (ulong)r.trim_waste);
        digest = fnv_mix(digest, (ulong)r.patterns_generated);
        digest = fnv_mix(digest, (ulong)r.simplex_pivots);
    }

    return digest;
}
