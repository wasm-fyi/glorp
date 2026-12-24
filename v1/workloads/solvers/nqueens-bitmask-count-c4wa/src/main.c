int solve_nqueens(int all_mask, int cols, int d1, int d2) {
    int avail;
    int count = 0;
    if (cols == all_mask) return 1;
    avail = all_mask & ~(cols | d1 | d2);
    for (; avail != 0; ) {
        int bit = avail & -avail;
        avail = avail - bit;
        count += solve_nqueens(all_mask, cols | bit, (d1 | bit) << 1, (d2 | bit) >> 1);
    }
    return count;
}

extern int benchmark() {
    int *counts = (int *)1024;
    int n;
    int acc = -2128831035;

    for (n = 4; n <= 11; n++) {
        int mask = (1 << n) - 1;
        int c = solve_nqueens(mask, 0, 0, 0);
        counts[n] = c;
        acc = (acc ^ (c * 31 + n)) * 16777619;
    }
    return acc;
}
