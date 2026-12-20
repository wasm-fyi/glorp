module main;

import tl2;
import vm;

@nogc nothrow:

private __gshared StmSystem g_stm;

pragma(inline, true)
private ulong fnv1a64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

extern(C) ulong benchmark() {
    StmSystem* stm = &g_stm;
    stm_init(stm);

    ulong sum_check = run_concurrent_stm(stm, 180);
    if (sum_check == 0xDEAD0002UL) {
        return 0xDEAD0002UL;
    }

    ulong h = 14695981039346656037UL;
    h = fnv1a64(h, sum_check);
    h = fnv1a64(h, stm.gv_clock);
    for (uint t = 0; t < NUM_WORKERS; t++) {
        h = fnv1a64(h, stm.workers[t].commits);
        h = fnv1a64(h, stm.workers[t].aborts);
    }
    for (uint i = 0; i < NUM_WORDS; i++) {
        h = fnv1a64(h, stm.mem[i]);
    }
    return h;
}
