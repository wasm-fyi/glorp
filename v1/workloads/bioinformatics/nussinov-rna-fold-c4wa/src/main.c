int can_pair(int a, int b) {
    if ((a == 0 && b == 3) || (a == 3 && b == 0)) {
        return 1;
    }
    if ((a == 1 && b == 2) || (a == 2 && b == 1)) {
        return 1;
    }
    if ((a == 2 && b == 3) || (a == 3 && b == 2)) {
        return 1;
    }
    return 0;
}

int nussinov_fold(int *seq, int *dp, int n) {
    int i;
    int j;
    int k;
    int span;
    int best;
    int cand;

    for (i = 0; i < n * n; i = i + 1) {
        dp[i] = 0;
    }

    for (span = 4; span < n; span = span + 1) {
        for (i = 0; i + span < n; i = i + 1) {
            j = i + span;
            best = dp[(i + 1) * n + j];
            cand = dp[i * n + (j - 1)];
            if (cand > best) {
                best = cand;
            }
            cand = dp[(i + 1) * n + (j - 1)] + can_pair(seq[i], seq[j]);
            if (cand > best) {
                best = cand;
            }
            for (k = i + 1; k < j; k = k + 1) {
                cand = dp[i * n + k] + dp[(k + 1) * n + j];
                if (cand > best) {
                    best = cand;
                }
            }
            dp[i * n + j] = best;
        }
    }
    return dp[n - 1];
}

extern int benchmark() {
    int *seq = (int *)1024;
    int *dp = (int *)2048;
    int n = 40;
    int trial;
    int i;
    int rng = (-1412567295);
    int pairs;
    int checksum = 1111638594;

    for (trial = 0; trial < 4; trial = trial + 1) {
        for (i = 0; i < n; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            seq[i] = (int)((rng >> 26) & 3);
        }
        pairs = nussinov_fold(seq, dp, n);
        checksum = (checksum * 16777619) ^ (pairs * 97 + dp[n + n - 2]);
    }
    return checksum;
}
