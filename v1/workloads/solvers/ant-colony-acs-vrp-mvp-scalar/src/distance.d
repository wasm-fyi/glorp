module distance;

import core.simd;
import ldc.intrinsics;
import types;

@nogc nothrow:

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

/// Precompute Euclidean distance matrix and heuristic (1/d)^beta using SIMD128
void buildDistanceAndCandidates(ref ACSWorkspace ws) {
    int n = ws.inst.numNodes;
    int nd = ws.inst.numDepots;
    float4 eps = splat4(1e-4f);

    for (int i = 0; i < n; ++i) {
        float4 xi = splat4(ws.inst.x[i]);
        float4 yi = splat4(ws.inst.y[i]);
        int rowOff = i * STRIDE;

        int j = 0;
        for (; j + 3 < n; j += 4) {
            float4 xj = *cast(const(float4)*)(&ws.inst.x[j]);
            float4 yj = *cast(const(float4)*)(&ws.inst.y[j]);
            float4 dx = xi - xj;
            float4 dy = yi - yj;
            float4 d2 = dx * dx + dy * dy;
            // Compute sqrt and eta^2 = 1 / (d2 + eps)
            for (int lane = 0; lane < 4; ++lane) {
                float dd2 = d2[lane];
                float d = llvm_sqrt(dd2);
                ws.dist[rowOff + j + lane] = d;
                float inv = 1.0f / (dd2 + 0.25f); // beta = 2.0 -> (1/d)^2 = 1/d^2
                ws.etaBeta[rowOff + j + lane] = inv;
            }
        }
        for (; j < n; ++j) {
            float dx = ws.inst.x[i] - ws.inst.x[j];
            float dy = ws.inst.y[i] - ws.inst.y[j];
            float d2 = dx * dx + dy * dy;
            ws.dist[rowOff + j] = llvm_sqrt(d2);
            ws.etaBeta[rowOff + j] = 1.0f / (d2 + 0.25f);
        }
    }

    // Nearest depot per customer
    for (int c = nd; c < n; ++c) {
        int bestD = 0;
        float bestDist = ws.dist[c * STRIDE + 0];
        for (int d = 1; d < nd; ++d) {
            float dd = ws.dist[c * STRIDE + d];
            if (dd < bestDist) {
                bestDist = dd;
                bestD = d;
            }
        }
        ws.nearestDepot[c] = bestD;
    }

    // Nearest CAND_K customer candidates for each node i
    int maxCand = ws.inst.numCustomers - 1;
    if (maxCand > CAND_K) maxCand = CAND_K;
    if (maxCand < 1) maxCand = 1;

    for (int i = 0; i < n; ++i) {
        int[MAX_NODES] order;
        int cnt = 0;
        for (int c = nd; c < n; ++c) {
            if (c != i) {
                order[cnt++] = c;
            }
        }
        // Partial selection sort for top CAND_K nearest customers
        int take = cnt < CAND_K ? cnt : CAND_K;
        int rowOff = i * STRIDE;
        for (int k = 0; k < take; ++k) {
            int bestIdx = k;
            float bestD = ws.dist[rowOff + order[k]];
            for (int m = k + 1; m < cnt; ++m) {
                float dm = ws.dist[rowOff + order[m]];
                if (dm < bestD) {
                    bestD = dm;
                    bestIdx = m;
                }
            }
            int tmp = order[k];
            order[k] = order[bestIdx];
            order[bestIdx] = tmp;
            ws.candList[i * CAND_K + k] = order[k];
        }
        ws.candCount[i] = take;
    }
}

/// Vectorized SIMD128 pheromone decay over the active matrix
void evaporatePheromonesSimd(ref ACSWorkspace ws, float factor) {
    float4 f4 = splat4(factor);
    int total = ws.inst.numNodes * STRIDE;
    float4* p = cast(float4*)ws.tau.ptr;
    int vecs = total >> 2;
    for (int i = 0; i < vecs; ++i) {
        p[i] = p[i] * f4;
    }
}

float computeRouteCost(ref const ACSWorkspace ws, ref const Route r) {
    if (r.len == 0) return 0.0f;
    float c = ws.dist[r.depot * STRIDE + r.stops[0]];
    for (int i = 0; i + 1 < r.len; ++i) {
        c += ws.dist[r.stops[i] * STRIDE + r.stops[i + 1]];
    }
    c += ws.dist[r.stops[r.len - 1] * STRIDE + r.depot];
    return c;
}
