module graph_gen;

import types;
import chu_liu;

@nogc nothrow:

// 1. Strongly cyclic ring-of-cliques: forces deeply nested zero-cost cycle contractions
void buildRingOfCliques(ref ChuLiuWorkspace ws, int numClusters, int clusterSize, ulong seed) {
    int n = numClusters * clusterSize;
    ws.initGraph(n, 0);
    ulong st = seed;

    // Sparse expensive backbone from root so every node is reachable
    for (int i = 1; i < n; ++i) {
        ws.addEdge(i - 1, i, 50000L + cast(long)(splitmix64(st) & 0x3fffUL));
    }

    for (int c = 0; c < numClusters; ++c) {
        int base = c * clusterSize;
        // Tight local cycles inside cluster
        for (int i = 0; i < clusterSize; ++i) {
            for (int j = 0; j < clusterSize; ++j) {
                if (i == j) continue;
                if (((i + 1) % clusterSize) == j || ((splitmix64(st) & 3UL) == 0UL)) {
                    long w = 10L + cast(long)(splitmix64(st) % 120UL);
                    ws.addEdge(base + i, base + j, w);
                }
            }
        }
        // Inter-cluster bridges forming macro-cycles
        int nextBase = ((c + 1) % numClusters) * clusterSize;
        int prevBase = ((c + numClusters - 1) % numClusters) * clusterSize;
        for (int k = 0; k < 4; ++k) {
            int u = base + cast(int)(splitmix64(st) % cast(ulong)clusterSize);
            int v = nextBase + cast(int)(splitmix64(st) % cast(ulong)clusterSize);
            ws.addEdge(u, v, 200L + cast(long)(splitmix64(st) % 600UL));
            int v2 = prevBase + cast(int)(splitmix64(st) % cast(ulong)clusterSize);
            ws.addEdge(u, v2, 250L + cast(long)(splitmix64(st) % 700UL));
        }
    }
}

// 2. Geometric asymmetric wind-field routing graph
void buildAsymmetricGridGraph(ref ChuLiuWorkspace ws, int rows, int cols, ulong seed) {
    int n = rows * cols;
    ws.initGraph(n, 0);
    ulong st = seed;

    for (int r = 0; r < rows; ++r) {
        for (int c = 0; c < cols; ++c) {
            int u = r * cols + c;
            if (c + 1 < cols) {
                ws.addEdge(u, u + 1, 20L + cast(long)(splitmix64(st) % 400UL));
                ws.addEdge(u + 1, u, 15L + cast(long)(splitmix64(st) % 350UL));
            }
            if (r + 1 < rows) {
                ws.addEdge(u, u + cols, 25L + cast(long)(splitmix64(st) % 450UL));
                ws.addEdge(u + cols, u, 18L + cast(long)(splitmix64(st) % 380UL));
            }
            if (r + 1 < rows && c + 1 < cols) {
                ws.addEdge(u, u + cols + 1, 40L + cast(long)(splitmix64(st) % 500UL));
                ws.addEdge(u + cols + 1, u, 30L + cast(long)(splitmix64(st) % 420UL));
            }
        }
    }
    // Add long-range shortcut edges
    int extra = n * 2;
    for (int i = 0; i < extra; ++i) {
        int u = cast(int)(splitmix64(st) % cast(ulong)n);
        int v = cast(int)(splitmix64(st) % cast(ulong)n);
        if (u != v && v != 0) {
            ws.addEdge(u, v, 50L + cast(long)(splitmix64(st) % 2000UL));
        }
    }
}

// 3. Scale-free cyclic dependency network with adversarial reverse cycles
void buildScaleFreeDigraph(ref ChuLiuWorkspace ws, int n, int avgDeg, ulong seed) {
    ws.initGraph(n, 0);
    ulong st = seed;

    for (int i = 1; i < n; ++i) {
        int p = cast(int)(splitmix64(st) % cast(ulong)i);
        ws.addEdge(p, i, 4000L + cast(long)(splitmix64(st) % 4000UL));
    }

    int totalEdges = n * avgDeg;
    for (int e = 0; e < totalEdges; ++e) {
        ulong r1 = splitmix64(st);
        ulong r2 = splitmix64(st);
        // Skewed preferential attachment index
        int u = cast(int)((r1 * (r1 & 0xffffUL)) % cast(ulong)n);
        int v = cast(int)(r2 % cast(ulong)n);
        if (u != v && v != 0) {
            long w = 5L + cast(long)((splitmix64(st)) % 1500UL);
            ws.addEdge(u, v, w);
        }
    }
}
