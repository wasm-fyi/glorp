int popcount9(int m) {
    int c = 0;
    for (; m != 0; ) {
        m = m & (m - 1);
        c++;
    }
    return c;
}

int solve_sudoku(int *grid, int *rmask, int *cmask, int *bmask) {
    int best_idx = -1;
    int best_cnt = 10;
    int best_cand = 0;
    int i;
    int r;
    int c;
    int b;
    int cand;

    for (i = 0; i < 81; i++) {
        if (grid[i] == 0) {
            r = i / 9;
            c = i - r * 9;
            b = (r / 3) * 3 + (c / 3);
            cand = 511 & ~(rmask[r] | cmask[c] | bmask[b]);
            if (cand == 0) return 0;
            int cnt = popcount9(cand);
            if (cnt < best_cnt) {
                best_cnt = cnt;
                best_idx = i;
                best_cand = cand;
                if (cnt == 1) break;
            }
        }
    }
    if (best_idx < 0) return 1;

    r = best_idx / 9;
    c = best_idx - r * 9;
    b = (r / 3) * 3 + (c / 3);
    cand = best_cand;

    for (i = 0; i < 9; i++) {
        int bit = 1 << i;
        if (cand & bit) {
            grid[best_idx] = i + 1;
            rmask[r] = rmask[r] | bit;
            cmask[c] = cmask[c] | bit;
            bmask[b] = bmask[b] | bit;
            if (solve_sudoku(grid, rmask, cmask, bmask)) return 1;
            grid[best_idx] = 0;
            rmask[r] = rmask[r] & ~bit;
            cmask[c] = cmask[c] & ~bit;
            bmask[b] = bmask[b] & ~bit;
        }
    }
    return 0;
}

extern int benchmark() {
    int *grid = (int *)1024;
    int *rmask = (int *)2048;
    int *cmask = (int *)2112;
    int *bmask = (int *)2176;
    int trial;
    int acc = -2128831035;

    for (trial = 0; trial < 8; trial++) {
        int i;
        for (i = 0; i < 81; i++) grid[i] = 0;
        for (i = 0; i < 9; i++) {
            rmask[i] = 0;
            cmask[i] = 0;
            bmask[i] = 0;
        }
        grid[0] = 5; grid[1] = 3; grid[4] = 7;
        grid[9] = 6; grid[12] = 1; grid[13] = 9; grid[14] = 5;
        grid[19] = 9; grid[20] = 8; grid[25] = 6;
        grid[27] = 8; grid[31] = 6; grid[35] = 3;
        grid[36] = 4; grid[39] = 8; grid[41] = 3; grid[44] = 1;
        grid[45] = 7; grid[49] = 2; grid[53] = 6;
        grid[55] = 6; grid[60] = 2; grid[61] = 8;
        grid[66] = 4; grid[67] = 1; grid[68] = 9; grid[71] = 5;
        grid[76] = 8; grid[79] = 7; grid[80] = 9;

        for (i = 0; i < 81; i++) {
            if (grid[i] != 0) {
                int v = ((grid[i] - 1 + trial) % 9) + 1;
                int r = i / 9;
                int c = i - r * 9;
                int b = (r / 3) * 3 + (c / 3);
                int bit = 1 << (v - 1);
                grid[i] = v;
                rmask[r] = rmask[r] | bit;
                cmask[c] = cmask[c] | bit;
                bmask[b] = bmask[b] | bit;
            }
        }
        solve_sudoku(grid, rmask, cmask, bmask);
        for (i = 0; i < 81; i++) {
            acc = (acc ^ (grid[i] * (i + 1))) * 16777619;
        }
    }
    return acc;
}
