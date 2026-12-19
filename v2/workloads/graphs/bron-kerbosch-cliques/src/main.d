module main;

import bitset256;
import bron_kerbosch;

@nogc nothrow:

align(16) __gshared Graph256 g_graph = void;
__gshared CliqueStats g_stats = void;

pragma(inline, true)
ulong splitmix64(ulong x) {
    x += 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

void buildBarabasiSocial(Graph256* g, int n, int mAttach, ulong seed) {
    g.clear(n);
    // Initial 6-clique seed core
    foreach (i; 0 .. 6) {
        foreach (j; i + 1 .. 6) {
            g.addEdge(i, j);
        }
    }
    int[512 * 4] stubs = void;
    int numStubs = 0;
    foreach (i; 0 .. 6) {
        foreach (j; i + 1 .. 6) {
            stubs[numStubs++] = i;
            stubs[numStubs++] = j;
        }
    }

    ulong rng = seed;
    foreach (v; 6 .. n) {
        int added = 0;
        int guard = 0;
        while (added < mAttach && guard < 64) {
            guard++;
            rng = splitmix64(rng);
            int target = stubs[cast(int)(rng % cast(ulong)numStubs)];
            if (target != v && !g.adj[v].testBit(target)) {
                g.addEdge(v, target);
                if (numStubs + 2 <= cast(int)stubs.length) {
                    stubs[numStubs++] = v;
                    stubs[numStubs++] = target;
                }
                added++;
            }
        }
    }

    // Plant two dense cliques of size 8 and 9 to exercise Tomita pruning
    foreach (i; 40 .. 48) {
        foreach (j; i + 1 .. 48) g.addEdge(i, j);
    }
    foreach (i; 120 .. 129) {
        foreach (j; i + 1 .. 129) g.addEdge(i, j);
    }
}

void buildOverlappingCommunities(Graph256* g, int n, ulong seed) {
    g.clear(n);
    // 14 overlapping communities of size 10 sharing 2 bridge nodes with neighbor community
    int pos = 0;
    foreach (c; 0 .. 14) {
        int end = pos + 10;
        if (end > n) break;
        foreach (i; pos .. end) {
            foreach (j; i + 1 .. end) {
                g.addEdge(i, j);
            }
        }
        pos += 8;
    }
    ulong rng = seed;
    foreach (_; 0 .. 180) {
        rng = splitmix64(rng);
        int u = cast(int)(rng % cast(ulong)n);
        rng = splitmix64(rng);
        int v = cast(int)(rng % cast(ulong)n);
        g.addEdge(u, v);
    }
}

void buildWattsStrogatzHub(Graph256* g, int n, ulong seed) {
    g.clear(n);
    foreach (i; 0 .. n) {
        foreach (k; 1 .. 5) {
            g.addEdge(i, (i + k) % n);
        }
    }
    ulong rng = seed;
    foreach (_; 0 .. 140) {
        rng = splitmix64(rng);
        int u = cast(int)(rng % cast(ulong)n);
        rng = splitmix64(rng);
        int v = cast(int)(rng % cast(ulong)n);
        g.addEdge(u, v);
    }
}

extern(C) ulong benchmark() {
    ulong acc = 14695981039346656037UL;

    buildBarabasiSocial(&g_graph, 224, 5, 0x424B434C49513131UL);
    enumerateMaximalCliques(&g_graph, &g_stats);
    if (g_stats.invalidCliques != 0 || g_stats.maxSize < 9) return 0xDEAD0001UL;
    acc = fnv1a64(acc, g_stats.totalCliques);
    acc = fnv1a64(acc, g_stats.maxSize);
    acc = fnv1a64(acc, g_stats.cliqueHash);

    buildOverlappingCommunities(&g_graph, 192, 0x424B434C49513232UL);
    enumerateMaximalCliques(&g_graph, &g_stats);
    if (g_stats.invalidCliques != 0 || g_stats.maxSize < 10) return 0xDEAD0002UL;
    acc = fnv1a64(acc, g_stats.totalCliques);
    acc = fnv1a64(acc, g_stats.maxSize);
    acc = fnv1a64(acc, g_stats.cliqueHash);

    buildWattsStrogatzHub(&g_graph, 200, 0x424B434C49513333UL);
    enumerateMaximalCliques(&g_graph, &g_stats);
    if (g_stats.invalidCliques != 0) return 0xDEAD0003UL;
    acc = fnv1a64(acc, g_stats.totalCliques);
    acc = fnv1a64(acc, g_stats.maxSize);
    acc = fnv1a64(acc, g_stats.cliqueHash);

    return acc;
}
