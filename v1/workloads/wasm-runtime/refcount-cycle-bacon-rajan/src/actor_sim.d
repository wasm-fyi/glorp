module actor_sim;

import node;
import collector;

extern(C) @nogc nothrow:

uint verifyGoldenKATs(NodePool* pool, BaconRajanGC* gc) {
    initPool(pool);
    initGC(gc, pool);

    // KAT 1: Self-cycle A -> A
    uint a = allocNode(pool, 1, 100);
    addEdge(gc, a, a);
    if (pool.nodes[a].rc != 2) return 0xDEAD0001;
    release(gc, a);
    if (pool.liveCount != 1) return 0xDEAD0002; // still cyclic until GC
    collectCycles(gc);
    if (pool.liveCount != 0) return 0xDEAD0003;

    // KAT 2: 3-node ring A -> B -> C -> A with external resurrection test
    uint n1 = allocNode(pool, 2, 1);
    uint n2 = allocNode(pool, 2, 2);
    uint n3 = allocNode(pool, 2, 3);
    addEdge(gc, n1, n2);
    addEdge(gc, n2, n3);
    addEdge(gc, n3, n1);
    // Drop external handle to n1 and n3, keep n2 alive!
    release(gc, n1);
    release(gc, n3);
    collectCycles(gc);
    uint[1] extAlive = [n2];
    if (!verifyHeapInvariants(gc, extAlive.ptr, 1)) return 0xDEAD0004;
    if (pool.liveCount != 3) return 0xDEAD0005;
    if (gc.stats.blackResurrections == 0) return 0xDEAD0006;

    // Now drop n2 -> whole 3-cycle must be collected
    release(gc, n2);
    collectCycles(gc);
    if (!verifyHeapInvariants(gc, null, 0)) return 0xDEAD0007;
    if (pool.liveCount != 0) return 0xDEAD0008;

    // KAT 3: Cycle pointing into live external subgraph (C1 <-> C2, C2 -> X -> Y, Ext -> X)
    uint c1 = allocNode(pool, 3, 10);
    uint c2 = allocNode(pool, 3, 20);
    uint x  = allocNode(pool, 3, 30);
    uint y  = allocNode(pool, 3, 40);
    addEdge(gc, c1, c2);
    addEdge(gc, c2, c1);
    addEdge(gc, c2, x);
    addEdge(gc, x, y);
    release(gc, y);
    release(gc, c2);
    release(gc, c1);
    collectCycles(gc);
    uint[1] extX = [x];
    if (!verifyHeapInvariants(gc, extX.ptr, 1)) return 0xDEAD0009;
    if (pool.liveCount != 2) return 0xDEAD000A; // X and Y must survive

    release(gc, x);
    collectCycles(gc);
    if (pool.liveCount != 0) return 0xDEAD000B;

    return 0;
}

private uint xorshift32(uint* s) {
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

ulong runActorSimulation(NodePool* pool, BaconRajanGC* gc) {
    initPool(pool);
    initGC(gc, pool);

    enum uint MAX_EXT = 256;
    uint[MAX_EXT] extHandles;
    uint extCount = 0;
    uint rng = 0x517CC1B7U;
    ulong digest = 14695981039346656037UL;

    for (uint epoch = 0; epoch < 10; epoch++) {
        // Spawn 6 cyclic actor clusters per epoch (ring sizes 3..14 + cross-links)
        for (uint c = 0; c < 6; c++) {
            uint ringLen = 3 + (xorshift32(&rng) % 12);
            uint[16] ring;
            for (uint i = 0; i < ringLen; i++) {
                ring[i] = allocNode(pool, cast(ubyte)((epoch + c) & 0xFF), (epoch << 12) | (c << 6) | i);
                if (ring[i] == INVALID_NODE) return 0xDEAD1000UL;
            }
            // Ring edges + chordal back-edges + optional link into existing external actor
            for (uint i = 0; i < ringLen; i++) {
                addEdge(gc, ring[i], ring[(i + 1) % ringLen]);
                if ((xorshift32(&rng) & 3) == 0 && ringLen >= 4) {
                    addEdge(gc, ring[i], ring[(i + 2) % ringLen]);
                }
                if (extCount > 0 && (xorshift32(&rng) & 3) == 0) {
                    uint target = extHandles[xorshift32(&rng) % extCount];
                    if (target != INVALID_NODE) {
                        addEdge(gc, ring[i], target);
                    }
                }
            }

            // Retain 1 or 2 external handles into this cluster, release the rest
            uint keepIdx = xorshift32(&rng) % ringLen;
            for (uint i = 0; i < ringLen; i++) {
                if (i == keepIdx && extCount < MAX_EXT) {
                    extHandles[extCount++] = ring[i];
                } else {
                    release(gc, ring[i]);
                }
            }
        }

        // Dynamic edge rewiring across existing external clusters
        if (extCount >= 4) {
            for (uint r = 0; r < 16; r++) {
                uint a = extHandles[xorshift32(&rng) % extCount];
                uint b = extHandles[xorshift32(&rng) % extCount];
                if (a != INVALID_NODE && b != INVALID_NODE && gc.pool.nodes[a].edgeCount > 0) {
                    uint slot = xorshift32(&rng) % gc.pool.nodes[a].edgeCount;
                    replaceEdge(gc, a, slot, b);
                }
            }
        }

        // Periodically drop half of the external handles to turn clusters into garbage cycles
        uint kept = 0;
        for (uint i = 0; i < extCount; i++) {
            if ((xorshift32(&rng) & 1) == 0) {
                release(gc, extHandles[i]);
            } else {
                extHandles[kept++] = extHandles[i];
            }
        }
        extCount = kept;

        // Run Bacon-Rajan cycle collector and assert full ground-truth heap invariants
        collectCycles(gc);
        if (!verifyHeapInvariants(gc, extHandles.ptr, extCount)) {
            return 0xDEAD2000UL | cast(ulong)epoch;
        }

        digest ^= cast(ulong)pool.liveCount * 0x9E3779B97F4A7C15UL;
        digest *= 1099511628211UL;
        digest ^= cast(ulong)gc.stats.cyclicFrees ^ (cast(ulong)gc.stats.blackResurrections << 20);
        digest *= 1099511628211UL;
    }

    // Drop all remaining external handles and verify 100% reclamation
    for (uint i = 0; i < extCount; i++) {
        release(gc, extHandles[i]);
    }
    extCount = 0;
    collectCycles(gc);
    if (!verifyHeapInvariants(gc, null, 0) || pool.liveCount != 0) {
        return 0xDEAD3000UL;
    }

    digest ^= cast(ulong)pool.totalAllocs ^ (cast(ulong)pool.totalFrees << 32);
    digest *= 1099511628211UL;
    digest ^= cast(ulong)gc.stats.acyclicFrees ^ (cast(ulong)gc.stats.cyclicFrees << 32);
    digest *= 1099511628211UL;
    return digest;
}
