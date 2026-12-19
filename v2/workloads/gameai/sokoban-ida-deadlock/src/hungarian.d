module hungarian;

import types;

// Exact Kuhn-Munkres (Hungarian) algorithm for minimum-weight bipartite matching
// between K boxes and K goals using precomputed push-distance matrix.
// Uses SIMD128 Vec4i32 for vectorized slack updates and dual potential maintenance.
// Returns minimum total push lower bound, or INF_DIST if no valid matching exists.
int hungarianLowerBound(
    const ref Level lvl,
    const ubyte* boxes,
    int k
) @nogc nothrow {
    if (k <= 0) return 0;

    // Fast path for small k=1..2
    if (k == 1) {
        return lvl.distMatrix[boxes[0]][0];
    }

    // Dual potentials u[0..k], v[0..k], matching p[0..k] (column -> row), way[0..k]
    // Padded to 8 (two Vec4i32 chunks) for SIMD128 acceleration
    int[9] u = 0;
    int[9] v = 0;
    int[9] p = 0;
    int[9] way = 0;

    // Cost matrix (1-indexed 1..k, padded to 8 columns)
    int[8][8] cost;
    for (int i = 0; i < k; i++) {
        int bc = boxes[i];
        for (int j = 0; j < k; j++) {
            cost[i][j] = lvl.distMatrix[bc][j];
        }
        for (int j = k; j < 8; j++) {
            cost[i][j] = INF_DIST;
        }
    }

    // Standard O(K^3) Jonker-Volgenant / Kuhn-Munkres potential-based augmentation
    for (int i = 1; i <= k; i++) {
        p[0] = i;
        int j0 = 0;
        // Pad minv to 8 elements (indices 1..8) as two SIMD Vec4i32 lanes
        Vec4i32 minvLo = [INF_DIST * 4, INF_DIST * 4, INF_DIST * 4, INF_DIST * 4];
        Vec4i32 minvHi = [INF_DIST * 4, INF_DIST * 4, INF_DIST * 4, INF_DIST * 4];
        int[9] minv;
        bool[9] used = false;

        // Initialize minv from SIMD constants
        for (int c = 0; c < 4; c++) {
            minv[c + 1] = minvLo[c];
            minv[c + 5] = minvHi[c];
        }

        do {
            used[j0] = true;
            int i0 = p[j0];
            int delta = INF_DIST * 4;
            int j1 = 0;

            int ui0 = u[i0];
            for (int j = 1; j <= k; j++) {
                if (!used[j]) {
                    int cur = cost[i0 - 1][j - 1] - ui0 - v[j];
                    if (cur < minv[j]) {
                        minv[j] = cur;
                        way[j] = j0;
                    }
                    if (minv[j] < delta) {
                        delta = minv[j];
                        j1 = j;
                    }
                }
            }

            // SIMD128 vectorized dual potential & slack update across lanes [1..4] and [5..8]
            Vec4i32 vDelta = delta;
            Vec4i32 maskLo = 0;
            Vec4i32 maskHi = 0;
            Vec4i32 vLo = 0;
            Vec4i32 vHi = 0;
            Vec4i32 mLo = 0;
            Vec4i32 mHi = 0;
            for (int c = 0; c < 4; c++) {
                maskLo[c] = used[c + 1] ? -1 : 0;
                maskHi[c] = used[c + 5] ? -1 : 0;
                vLo[c] = v[c + 1];
                vHi[c] = v[c + 5];
                mLo[c] = minv[c + 1];
                mHi[c] = minv[c + 5];
            }

            // used => v[j] -= delta; unused => minv[j] -= delta
            vLo = vLo - (vDelta & maskLo);
            vHi = vHi - (vDelta & maskHi);
            mLo = mLo - (vDelta & (~maskLo));
            mHi = mHi - (vDelta & (~maskHi));

            for (int c = 0; c < 4; c++) {
                v[c + 1] = vLo[c];
                v[c + 5] = vHi[c];
                minv[c + 1] = mLo[c];
                minv[c + 5] = mHi[c];
            }

            // Update u[p[j]] for all used columns including column 0
            for (int j = 0; j <= k; j++) {
                if (used[j]) {
                    u[p[j]] += delta;
                }
            }

            j0 = j1;
        } while (p[j0] != 0);

        do {
            int j1 = way[j0];
            p[j0] = p[j1];
            j0 = j1;
        } while (j0 != 0);
    }

    int total = 0;
    for (int j = 1; j <= k; j++) {
        int r = p[j] - 1;
        int c = cost[r][j - 1];
        if (c >= INF_DIST) return INF_DIST;
        total += c;
    }
    return total;
}
