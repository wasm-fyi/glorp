module main;

import node;
import collector;
import actor_sim;

extern(C) @nogc nothrow:

__gshared NodePool g_pool;
__gshared BaconRajanGC g_gc;

ulong benchmark() {
    uint err = verifyGoldenKATs(&g_pool, &g_gc);
    if (err != 0) return cast(ulong)err;

    ulong h = 14695981039346656037UL;
    h ^= cast(ulong)g_gc.stats.cyclicFrees;
    h *= 1099511628211UL;
    h ^= cast(ulong)g_gc.stats.blackResurrections;
    h *= 1099511628211UL;

    ulong sim = runActorSimulation(&g_pool, &g_gc);
    if ((sim >> 16) == 0xDEADUL) return sim;

    h ^= sim;
    h *= 1099511628211UL;
    return h;
}
