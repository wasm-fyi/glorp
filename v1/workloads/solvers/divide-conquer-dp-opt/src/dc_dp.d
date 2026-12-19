module dc_dp;

extern(C) @nogc nothrow:

enum uint MAX_N = 1536;
enum uint MAX_VAL = 256;
enum double INF_D = 1e30;
enum ulong INF_U = 1_000_000_000_000_000UL;

struct KMeansWorkspace {
    double[MAX_N + 1] prefW;
    double[MAX_N + 1] prefWX;
    double[MAX_N + 1] prefWX2;
    double[MAX_N + 1] dpPrev;
    double[MAX_N + 1] dpCurr;
    double[MAX_N + 1] dpNaivePrev;
    double[MAX_N + 1] dpNaiveCurr;
    uint[MAX_N + 1] optSplit;
}

struct PairWindowWorkspace {
    uint[MAX_N + 1] arr;
    uint[MAX_VAL] freq;
    ulong curCost;
    int curL;
    int curR;
    ulong[MAX_N + 1] dpPrev;
    ulong[MAX_N + 1] dpCurr;
    ulong[MAX_N + 1] dpNaivePrev;
    ulong[MAX_N + 1] dpNaiveCurr;
}

private double kmeans_cost(const KMeansWorkspace* ws, int l, int r) {
    if (l > r) return 0.0;
    double sw  = ws.prefW[r]   - ws.prefW[l - 1];
    double swx = ws.prefWX[r]  - ws.prefWX[l - 1];
    double swx2 = ws.prefWX2[r] - ws.prefWX2[l - 1];
    if (sw <= 0.0) return 0.0;
    double res = swx2 - (swx * swx) / sw;
    return res < 0.0 ? 0.0 : res;
}

private void kmeans_dc_rec(KMeansWorkspace* ws, int l, int r, int optL, int optR) {
    if (l > r) return;
    int mid = l + ((r - l) >> 1);
    double best = INF_D;
    int bestK = optL;
    int hi = optR < mid - 1 ? optR : mid - 1;
    for (int j = optL; j <= hi; j++) {
        double cand = ws.dpPrev[j] + kmeans_cost(ws, j + 1, mid);
        if (cand < best) {
            best = cand;
            bestK = j;
        }
    }
    ws.dpCurr[mid] = best;
    ws.optSplit[mid] = cast(uint)bestK;
    kmeans_dc_rec(ws, l, mid - 1, optL, bestK);
    kmeans_dc_rec(ws, mid + 1, r, bestK, optR);
}

double solve_kmeans_1d_dc(KMeansWorkspace* ws, uint n, uint kGroups) {
    ws.dpPrev[0] = 0.0;
    for (uint i = 1; i <= n; i++) ws.dpPrev[i] = INF_D;

    for (uint k = 1; k <= kGroups; k++) {
        ws.dpCurr[0] = INF_D;
        for (uint i = 1; i < k; i++) ws.dpCurr[i] = INF_D;
        kmeans_dc_rec(ws, cast(int)k, cast(int)n, cast(int)(k - 1), cast(int)(n - 1));
        for (uint i = 0; i <= n; i++) ws.dpPrev[i] = ws.dpCurr[i];
    }
    return ws.dpPrev[n];
}

double solve_kmeans_1d_naive(KMeansWorkspace* ws, uint n, uint kGroups) {
    ws.dpNaivePrev[0] = 0.0;
    for (uint i = 1; i <= n; i++) ws.dpNaivePrev[i] = INF_D;

    for (uint k = 1; k <= kGroups; k++) {
        for (uint i = 0; i <= n; i++) ws.dpNaiveCurr[i] = INF_D;
        for (uint i = k; i <= n; i++) {
            double best = INF_D;
            for (uint j = k - 1; j < i; j++) {
                double cand = ws.dpNaivePrev[j] + kmeans_cost(ws, cast(int)(j + 1), cast(int)i);
                if (cand < best) best = cand;
            }
            ws.dpNaiveCurr[i] = best;
        }
        for (uint i = 0; i <= n; i++) ws.dpNaivePrev[i] = ws.dpNaiveCurr[i];
    }
    return ws.dpNaivePrev[n];
}

private void pair_reset_window(PairWindowWorkspace* ws) {
    for (uint v = 0; v < MAX_VAL; v++) ws.freq[v] = 0;
    ws.curL = 1;
    ws.curR = 0;
    ws.curCost = 0;
}

private ulong pair_window_cost(PairWindowWorkspace* ws, int l, int r) {
    while (ws.curL > l) {
        ws.curL--;
        uint val = ws.arr[ws.curL];
        ws.curCost += ws.freq[val];
        ws.freq[val]++;
    }
    while (ws.curR < r) {
        ws.curR++;
        uint val = ws.arr[ws.curR];
        ws.curCost += ws.freq[val];
        ws.freq[val]++;
    }
    while (ws.curL < l) {
        uint val = ws.arr[ws.curL];
        ws.freq[val]--;
        ws.curCost -= ws.freq[val];
        ws.curL++;
    }
    while (ws.curR > r) {
        uint val = ws.arr[ws.curR];
        ws.freq[val]--;
        ws.curCost -= ws.freq[val];
        ws.curR--;
    }
    return ws.curCost;
}

private void pair_dc_rec(PairWindowWorkspace* ws, int l, int r, int optL, int optR) {
    if (l > r) return;
    int mid = l + ((r - l) >> 1);
    ulong best = INF_U;
    int bestK = optL;
    int hi = optR < mid - 1 ? optR : mid - 1;
    for (int j = optL; j <= hi; j++) {
        ulong c = pair_window_cost(ws, j + 1, mid);
        ulong cand = ws.dpPrev[j] + c;
        if (cand < best) {
            best = cand;
            bestK = j;
        }
    }
    ws.dpCurr[mid] = best;
    pair_dc_rec(ws, l, mid - 1, optL, bestK);
    pair_dc_rec(ws, mid + 1, r, bestK, optR);
}

ulong solve_pair_partition_dc(PairWindowWorkspace* ws, uint n, uint kGroups) {
    ws.dpPrev[0] = 0;
    for (uint i = 1; i <= n; i++) ws.dpPrev[i] = INF_U;

    for (uint k = 1; k <= kGroups; k++) {
        pair_reset_window(ws);
        ws.dpCurr[0] = INF_U;
        for (uint i = 1; i < k; i++) ws.dpCurr[i] = INF_U;
        pair_dc_rec(ws, cast(int)k, cast(int)n, cast(int)(k - 1), cast(int)(n - 1));
        for (uint i = 0; i <= n; i++) ws.dpPrev[i] = ws.dpCurr[i];
    }
    return ws.dpPrev[n];
}

ulong solve_pair_partition_naive(PairWindowWorkspace* ws, uint n, uint kGroups) {
    ws.dpNaivePrev[0] = 0;
    for (uint i = 1; i <= n; i++) ws.dpNaivePrev[i] = INF_U;

    for (uint k = 1; k <= kGroups; k++) {
        for (uint i = 0; i <= n; i++) ws.dpNaiveCurr[i] = INF_U;
        for (uint i = k; i <= n; i++) {
            pair_reset_window(ws);
            ulong best = INF_U;
            for (uint j = i - 1; ; j--) {
                ulong c = pair_window_cost(ws, cast(int)(j + 1), cast(int)i);
                ulong cand = ws.dpNaivePrev[j] + c;
                if (cand < best) best = cand;
                if (j == k - 1) break;
            }
            ws.dpNaiveCurr[i] = best;
        }
        for (uint i = 0; i <= n; i++) ws.dpNaivePrev[i] = ws.dpNaiveCurr[i];
    }
    return ws.dpNaivePrev[n];
}
