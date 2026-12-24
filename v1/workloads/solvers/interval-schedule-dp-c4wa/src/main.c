int sort_jobs(int *st, int *fn, int *wt, int n) {
    int i;
    int j;
    for (i = 1; i < n; i++) {
        int ks = st[i];
        int kf = fn[i];
        int kw = wt[i];
        j = i - 1;
        for (; j >= 0 && fn[j] > kf; j--) {
            st[j + 1] = st[j];
            fn[j + 1] = fn[j];
            wt[j + 1] = wt[j];
        }
        st[j + 1] = ks;
        fn[j + 1] = kf;
        wt[j + 1] = kw;
    }
    return 0;
}

int latest_non_conflict(int *fn, int idx, int start_time) {
    int lo = 0;
    int hi = idx - 1;
    int ans = -1;
    for (; lo <= hi; ) {
        int mid = (lo + hi) >> 1;
        if (fn[mid] <= start_time) {
            ans = mid;
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return ans;
}

extern int benchmark() {
    int *st = (int *)1024;
    int *fn = (int *)3072;
    int *wt = (int *)5120;
    int *dp = (int *)7168;
    int n = 160;
    int trial;
    int seed = 88442211;
    int acc = -2128831035;

    for (trial = 0; trial < 24; trial++) {
        int i;
        for (i = 0; i < n; i++) {
            int s;
            int d;
            seed = seed * 1664525 + 1013904223;
            s = (seed >> 16) & 511;
            seed = seed * 1664525 + 1013904223;
            d = ((seed >> 16) & 63) + 5;
            seed = seed * 1664525 + 1013904223;
            st[i] = s;
            fn[i] = s + d;
            wt[i] = ((seed >> 16) & 255) + 10;
        }
        sort_jobs(st, fn, wt, n);
        dp[0] = wt[0];
        for (i = 1; i < n; i++) {
            int p = latest_non_conflict(fn, i, st[i]);
            int take = wt[i] + (p >= 0 ? dp[p] : 0);
            int skip = dp[i - 1];
            dp[i] = take > skip ? take : skip;
        }
        acc = (acc ^ dp[n - 1]) * 16777619;
        acc = (acc ^ dp[n >> 1]) * 16777619;
    }
    return acc;
}
