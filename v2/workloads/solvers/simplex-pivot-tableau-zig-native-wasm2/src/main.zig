// Bounded integer-scaled simplex pivot iterations on small LP tableaus.

const ROWS = 6; // 5 constraints + 1 objective row
const COLS = 10; // 4 vars + 5 slacks + 1 RHS
const SCALE: i32 = 256;

export fn benchmark() u32 {
    var init_tab: [ROWS * COLS]i32 = undefined;
    var tab: [ROWS * COLS]i32 = undefined;
    var seed: u32 = 0x51AA_9107;
    var hash: u32 = 0x9E37_79B9;

    for (0..32) |_| {
        for (0..ROWS * COLS) |i| init_tab[i] = 0;

        // Build feasible LP: A*x <= b, maximize c*x
        for (0..5) |r| {
            for (0..4) |c| {
                seed = seed *% 1664525 +% 1013904223;
                init_tab[r * COLS + c] = @as(i32, @intCast(1 + ((seed >> 20) & 7))) *% SCALE;
            }
            init_tab[r * COLS + (4 + r)] = SCALE; // slack variable
            seed = seed *% 1664525 +% 1013904223;
            init_tab[r * COLS + (COLS - 1)] = @as(i32, @intCast(40 + ((seed >> 18) & 63))) *% SCALE;
        }
        // Objective row (negative reduced costs for maximization)
        for (0..4) |c| {
            seed = seed *% 1664525 +% 1013904223;
            init_tab[5 * COLS + c] = -%@as(i32, @intCast(2 + ((seed >> 20) & 15))) *% SCALE;
        }

        @memcpy(tab[0 .. ROWS * COLS], init_tab[0 .. ROWS * COLS]);

        // Perform up to 12 bounded simplex pivots
        for (0..12) |_| {
            // Entering column: most negative in objective row
            var pcol: usize = COLS;
            var min_c: i32 = 0;
            for (0..COLS - 1) |c| {
                const v = tab[5 * COLS + c];
                if (v < min_c) {
                    min_c = v;
                    pcol = c;
                }
            }
            if (pcol == COLS) break;

            // Leaving row: minimum positive ratio RHS / A[r, pcol]
            var prow: usize = ROWS;
            var best_ratio: i32 = 0x7FFF_FFFF;
            for (0..5) |r| {
                const a = tab[r * COLS + pcol];
                if (a > 0) {
                    const ratio = @divTrunc(tab[r * COLS + (COLS - 1)] *% SCALE, a);
                    if (ratio >= 0 and ratio < best_ratio) {
                        best_ratio = ratio;
                        prow = r;
                    }
                }
            }
            if (prow == ROWS) break;

            const piv = tab[prow * COLS + pcol];
            if (piv == 0) break;
            for (0..COLS) |c| {
                tab[prow * COLS + c] = @divTrunc(tab[prow * COLS + c] *% SCALE, piv);
            }
            for (0..ROWS) |r| {
                if (r == prow) continue;
                const factor = tab[r * COLS + pcol];
                if (factor == 0) continue;
                for (0..COLS) |c| {
                    tab[r * COLS + c] -%= @divTrunc(factor *% tab[prow * COLS + c], SCALE);
                }
            }
        }

        hash = (hash *% 31) ^ @as(u32, @bitCast(tab[5 * COLS + (COLS - 1)]));
    }
    return hash;
}
